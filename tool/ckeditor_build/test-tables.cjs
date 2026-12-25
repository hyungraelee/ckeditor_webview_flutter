// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';

// Optional real-browser tests; see CONTRIBUTING.md for Playwright setup.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { chromium } = require('playwright');

const assets = path.resolve(__dirname, '../../assets/editor');
const generated = process.env.CKEDITOR_TEST_ASSET;
const tableHtml = '<table><tbody><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></tbody></table>';

test('real CKEditor opt-in table editing', { timeout: 60000 }, async t => {
  const server = http.createServer((request, response) => {
    const name = new URL(request.url, 'http://localhost').pathname.slice(1) || 'index.html';
    if (!['index.html', 'editor.js', 'editor.css', 'ckeditor.js', 'ckeditor.css'].includes(name)) {
      response.writeHead(404).end();
      return;
    }
    const file = generated && name === 'index.html' ? path.resolve(generated) : path.join(assets, name);
    response.setHeader('Content-Type', name.endsWith('.css') ? 'text/css'
      : name.endsWith('.js') ? 'text/javascript' : 'text/html');
    response.end(fs.readFileSync(file));
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  let browser;
  t.after(async () => {
    if (browser) await browser.close();
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
  });
  browser = await chromium.launch({
    channel: process.env.CKEDITOR_TEST_BROWSER_CHANNEL || undefined, headless: true,
  });

  async function editor(t, options = {}, browserOptions = {}) {
    const page = await browser.newPage({ viewport: { width: 390, height: 844 }, ...browserOptions });
    t.after(() => page.close());
    page.setDefaultTimeout(10000);
    await page.route('**/*', route => new URL(route.request().url()).hostname === '127.0.0.1'
      ? route.continue() : route.abort());
    await page.goto(`http://127.0.0.1:${server.address().port}/`);
    await page.waitForFunction(() => window.CKEDITOR?.ClassicEditor && window.ckBridge);
    await page.evaluate(async options => {
      window.testMessages = [];
      window.CkEditorChannel = { postMessage: data => window.testMessages.push(JSON.parse(data)) };
      const create = window.CKEDITOR.ClassicEditor.create.bind(window.CKEDITOR.ClassicEditor);
      window.CKEDITOR.ClassicEditor.create = async (...args) => {
        window.testEditor = await create(...args);
        return window.testEditor;
      };
      await window.ckBridge.initialize({ initialHtml: '', uiLanguage: 'en', licenseKey: 'GPL',
        enableTables: true, toolbarItems: ['insertTable', '|', 'sourceEditing'], ...options });
    }, options);
    const messages = await page.evaluate(() => window.testMessages);
    assert.ok(messages.some(event => event.type === 'ready'), JSON.stringify(messages));
    assert.equal(messages.some(event => event.type === 'error'), false, JSON.stringify(messages));
    return page;
  }

  async function invoke(page, command, args = []) {
    const result = await page.evaluate(([command, args]) => JSON.parse(window.ckBridge.invoke(command, args)), [command, args]);
    assert.equal(result.ok, true, JSON.stringify(result));
    return result.data;
  }

  await t.test('disabled default preserves the previous table conversion and toolbar', async t => {
    const page = await editor(t, { enableTables: false, toolbarItems: null, initialHtml: tableHtml });
    assert.equal(await invoke(page, 'getHtml'), '<p>A</p><p>B</p><p>C</p><p>D</p>');
    assert.equal(await page.evaluate(() => window.testEditor.plugins.has('Table')), false);
    assert.equal(await page.getByRole('button', { name: 'Insert table', exact: true }).count(), 0);
  });

  await t.test('enabled tables round-trip with hidden toolbar buttons and source editing', async t => {
    const page = await editor(t, { initialHtml: tableHtml, toolbarItems: ['sourceEditing'], changeDebounceMs: 10000 });
    const normalized = '<figure class="table">' + tableHtml + '</figure>';
    assert.equal(await invoke(page, 'getHtml'), normalized);
    await invoke(page, 'setHtml', [normalized]);
    assert.equal(await invoke(page, 'getHtml'), normalized);
    await page.getByRole('button', { name: /^Source(?: editing)?$/ }).click();
    await page.locator('.ck-source-editing-area textarea').fill(tableHtml.replace('A', '한국어'));
    assert.equal(await invoke(page, 'getHtml'), normalized.replace('A', '한국어'));
  });

  await t.test('table editing and source edits update optional content statistics', async t => {
    const page = await editor(t, { enableContentStats: true, initialHtml: tableHtml, changeDebounceMs: 0 });
    const initial = await invoke(page, 'getContentStats');
    assert.equal(initial.isEmpty, false);
    for (const text of ['A', 'B', 'C', 'D']) assert.ok(initial.text.includes(text));
    await page.locator('.ck-content td').first().click();
    await page.keyboard.type('New');
    await page.waitForFunction(() => window.testMessages.some(event =>
      event.type === 'contentStats' && event.data.text.includes('New')));
    assert.match(await invoke(page, 'getHtml'), /<td>[^<]*New[^<]*<\/td>/);
    await page.getByRole('button', { name: /^Source(?: editing)?$/ }).click();
    await page.locator('.ck-source-editing-area textarea').fill(tableHtml.replace('A', '한국어'));
    const updated = await invoke(page, 'getContentStats');
    assert.ok(updated.text.includes('한국어'));
    assert.equal(updated.isEmpty, false);
    assert.match(await invoke(page, 'getHtml'), /<td>한국어<\/td>/);
    await invoke(page, 'clear');
    assert.deepEqual(await invoke(page, 'getContentStats'), { text: '', isEmpty: true });
  });

  await t.test('the enabled default toolbar exposes insertion through narrow-screen overflow', async t => {
    const page = await editor(t, { toolbarItems: null });
    await page.locator('.ck-toolbar__grouped-dropdown > button').click();
    await page.getByRole('button', { name: 'Insert table', exact: true }).click();
    const cell = page.locator('.ck-insert-table-dropdown-grid-box[data-row="1"][data-column="2"]');
    await cell.hover();
    await cell.click();
    await page.keyboard.type('First');
    await page.keyboard.press('Tab');
    await page.keyboard.type('Second');
    assert.match(await invoke(page, 'getHtml'), /<td>First<\/td><td>Second<\/td>/);
  });

  await t.test('insert picker and contextual menus edit rows, columns, and headers', async t => {
    const page = await editor(t);
    await page.getByRole('button', { name: 'Insert table', exact: true }).click();
    await page.locator('.ck-insert-table-dropdown-grid-box[data-row="2"][data-column="2"]').hover();
    await page.locator('.ck-insert-table-dropdown-grid-box[data-row="2"][data-column="2"]').click();
    assert.equal(await page.locator('.ck-content tbody tr').count(), 2);
    assert.equal(await page.locator('.ck-content td').count(), 4);
    await page.locator('.ck-content td').first().click();
    await page.getByRole('button', { name: 'Row', exact: true }).click();
    await page.getByRole('button', { name: 'Insert row below', exact: true }).click();
    assert.equal(await page.locator('.ck-content tr').count(), 3);
    await page.getByRole('button', { name: 'Column', exact: true }).click();
    await page.getByRole('button', { name: 'Insert column right', exact: true }).click();
    assert.equal(await page.locator('.ck-content td').count(), 9);
    await page.getByRole('button', { name: 'Column', exact: true }).click();
    await page.getByRole('button', { name: 'Delete column', exact: true }).click();
    assert.equal(await page.locator('.ck-content td').count(), 6);
    await page.getByRole('button', { name: 'Row', exact: true }).click();
    await page.getByRole('button', { name: 'Delete row', exact: true }).click();
    assert.equal(await page.locator('.ck-content tr').count(), 2);
    await page.getByRole('button', { name: 'Row', exact: true }).click();
    await page.getByText('Header row', { exact: true }).click();
    assert.match(await invoke(page, 'getHtml'), /<thead>/);
  });

  await t.test('touch insertion works without hovering over the grid first', async t => {
    const page = await editor(t, {}, { isMobile: true, hasTouch: true });
    await page.getByRole('button', { name: 'Insert table', exact: true }).tap();
    await page.locator('.ck-insert-table-dropdown-grid-box[data-row="2"][data-column="2"]').tap();
    assert.equal(await page.locator('.ck-content td').count(), 4);
  });

  await t.test('merge and split controls preserve cell contents and support undo', async t => {
    const page = await editor(t, { initialHtml: tableHtml });
    await page.locator('.ck-content td').first().click();
    await page.getByRole('button', { name: 'Merge cells', exact: true }).last().click();
    await page.getByRole('button', { name: 'Merge cell right', exact: true }).click();
    assert.match(await invoke(page, 'getHtml'), /<td colspan="2"><p>A<\/p><p>B<\/p><\/td>/);
    await page.getByRole('button', { name: 'Merge cells', exact: true }).last().click();
    await page.getByRole('button', { name: 'Split cell vertically', exact: true }).click();
    assert.equal(await page.locator('.ck-content td').count(), 4);
    await page.evaluate(() => window.testEditor.execute('undo'));
    assert.equal(await page.locator('.ck-content td[colspan="2"]').count(), 1);
  });

  await t.test('auto-height captures table balloons and multi-cell selections', async t => {
    const page = await editor(t, { initialHtml: tableHtml, autoHeight: true, minHeight: 80 });
    await page.locator('.ck-content td').first().click();
    await page.waitForFunction(() => window.testMessages.filter(event => event.type === 'resize').at(-1)?.data.captureGestures);
    const before = await page.evaluate(() => window.testMessages.filter(event => event.type === 'resize').at(-1).data.height);
    await page.evaluate(() => window.testEditor.plugins.get('WidgetToolbarRepository').forceDisabled('test'));
    await page.waitForFunction(() => window.testMessages.filter(event => event.type === 'resize').at(-1)?.data.captureGestures === false);
    await page.evaluate(() => {
      const editor = window.testEditor;
      editor.execute('selectTableRow');
    });
    assert.ok(await page.evaluate(() => window.testEditor.plugins.get('TableSelection').getSelectedTableCells()?.length));
    assert.equal(await page.evaluate(() => window.getSelection().isCollapsed), true);
    await page.waitForFunction(() => window.testMessages.filter(event => event.type === 'resize').at(-1)?.data.captureGestures === true);
    await page.evaluate(() => window.testEditor.plugins.get('WidgetToolbarRepository').clearForceDisabled('test'));
    await page.getByRole('button', { name: 'Row', exact: true }).click();
    await page.getByRole('button', { name: 'Insert row below', exact: true }).click();
    await page.waitForFunction(before => window.testMessages.filter(event => event.type === 'resize').at(-1)?.data.height > before, before);
  });

  await t.test('wide tables scroll locally without expanding the page in either height mode', async t => {
    for (const autoHeight of [false, true]) {
      const row = '<tr>' + Array.from({ length: 8 }, (_, i) => '<td>Column' + i + '</td>').join('') + '</tr>';
      const header = '<thead><tr>' + Array.from({ length: 8 }, (_, i) => '<th>Header' + i + '</th>').join('') + '</tr></thead>';
      const page = await editor(t, { autoHeight, initialHtml: '<table>' + header + '<tbody>' + row + '</tbody></table>',
        customCss: '#editor-container .ck-content .table td { min-width: 120px; }' });
      const geometry = await page.evaluate(() => {
        const table = document.querySelector('.ck-content .table > table');
        table.scrollLeft = 150;
        return { scroll: table.scrollLeft, width: table.clientWidth, content: table.scrollWidth,
          pageWidth: document.documentElement.scrollWidth, viewport: window.innerWidth,
          headers: [...table.querySelectorAll('th')].map(cell => cell.getBoundingClientRect().width),
          cells: [...table.querySelectorAll('td')].map(cell => cell.getBoundingClientRect().width) };
      });
      assert.ok(geometry.content > geometry.width, JSON.stringify(geometry));
      assert.ok(geometry.scroll > 0, JSON.stringify(geometry));
      assert.ok(geometry.pageWidth <= geometry.viewport, JSON.stringify(geometry));
      assert.ok(geometry.headers.every((width, index) => Math.abs(width - geometry.cells[index]) <= 1),
        'header/body columns must stay aligned');
      // Touch drags start in a cell. Chrome 124 on Android does not scroll the
      // table when the cell contains them; desktop Chrome does not show this.
      assert.deepEqual(await page.evaluate(() => ['.ck-content', '.ck-content th', '.ck-content td'].map(selector =>
        getComputedStyle(document.querySelector(selector)).overscrollBehavior)), ['contain', 'auto', 'auto']);
    }
  });

  await t.test('auto-height reports the visible area of tables that scroll sideways', async t => {
    const page = await editor(t, { initialHtml: tableHtml + '<table><tbody><tr><td>Wide</td></tr></tbody></table>',
      autoHeight: true, customCss: '#editor-container .ck-content .table:last-child td { min-width: 240px; }' });
    const layout = () => page.evaluate(() => window.testMessages.filter(event => event.type === 'resize').at(-1)?.data);
    await page.waitForFunction(() => window.testMessages.some(event => event.type === 'resize'));
    const narrow = await layout();
    assert.deepEqual(narrow.wideTables, []);
    // The added column changes only the width of the table, not the editor height.
    await page.evaluate(() => {
      const editor = window.testEditor;
      const cell = editor.model.document.getRoot().getChild(1).getChild(0).getChild(0);
      editor.model.change(writer => writer.setSelection(cell, 'in'));
      editor.execute('insertTableColumnRight');
    });
    await page.waitForFunction(() => window.testMessages.at(-1)?.data?.wideTables?.length === 1);
    const wide = await layout();
    assert.equal(wide.height, narrow.height);
    const area = await page.locator('.ck-content .table > table').last().boundingBox();
    assert.deepEqual(wide.wideTables, [{ left: Math.round(area.x), top: Math.round(area.y),
      right: Math.round(area.x + area.width), bottom: Math.round(area.y + area.height) }]);
    assert.ok(wide.wideTables[0].right <= 390, JSON.stringify(wide));
    await page.evaluate(() => window.testEditor.execute('undo'));
    await page.waitForFunction(() => window.testMessages.filter(event => event.type === 'resize')
      .at(-1).data.wideTables.length === 0);
  });

  await t.test('read-only disables table commands while preserving HTML', async t => {
    const page = await editor(t, { initialHtml: tableHtml, readOnly: true });
    assert.equal(await page.evaluate(() => window.testEditor.commands.get('insertTable').isEnabled), false);
    assert.equal(await invoke(page, 'getHtml'), '<figure class="table">' + tableHtml + '</figure>');
    await invoke(page, 'setReadOnly', [false]);
    await page.locator('.ck-content td').first().click();
    assert.equal(await page.evaluate(() => window.testEditor.commands.get('insertTableRowBelow').isEnabled), true);
  });

  await t.test('horizontal scrolling keeps selection handles and outside-paragraph controls usable', async t => {
    for (const autoHeight of [false, true]) {
      const page = await editor(t, { autoHeight, initialHtml: '<p>Before</p>' + tableHtml + '<p>After</p>',
        customCss: '#editor-container .ck-content .table td { min-width: 240px; }' });
      const figure = page.locator('.ck-content .table');
      await page.evaluate(() => {
        const editor = window.testEditor;
        editor.model.change(writer => writer.setSelection(editor.model.document.getRoot().getChild(1), 'on'));
        editor.editing.view.focus();
      });
      assert.ok(await figure.locator(':scope > table').evaluate(table => {
        table.scrollLeft = 120;
        return table.scrollLeft;
      }) > 0);
      const handle = figure.locator('.ck-widget__selection-handle');
      for (const selector of ['.ck-widget__selection-handle', '.ck-widget__type-around__button_before',
        '.ck-widget__type-around__button_after']) {
        assert.equal(await figure.locator(selector).evaluate(element => {
          const rect = element.getBoundingClientRect();
          const hit = document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2);
          return element === hit || element.contains(hit);
        }), true, `${selector} must not be clipped`);
      }
      await handle.click();
      await figure.locator('.ck-widget__type-around__button_after').click();
      await page.keyboard.type('After table');
      assert.match(await invoke(page, 'getHtml'), /<\/figure><p>After table<\/p>/);
      await handle.click();
      await figure.locator('.ck-widget__type-around__button_before').click();
      await page.keyboard.type('Before table');
      assert.match(await invoke(page, 'getHtml'), /<p>Before table<\/p><figure/);
    }
  });
});
