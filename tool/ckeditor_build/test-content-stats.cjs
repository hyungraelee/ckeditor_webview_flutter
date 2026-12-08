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

test('real CKEditor optional content statistics', { timeout: 60000 }, async t => {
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

  async function editor(t, options = {}) {
    const page = await browser.newPage();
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
      await window.ckBridge.initialize({ initialHtml: '',
        toolbarItems: ['sourceEditing'], uiLanguage: 'en', licenseKey: 'GPL', ...options });
    }, options);
    const messages = await page.evaluate(() => window.testMessages);
    assert.ok(messages.some(event => event.type === 'ready'), JSON.stringify(messages));
    assert.equal(messages.some(event => event.type === 'error'), false, JSON.stringify(messages));
    return page;
  }

  async function invoke(page, command, args = []) {
    return page.evaluate(([command, args]) => JSON.parse(window.ckBridge.invoke(command, args)), [command, args]);
  }

  async function stats(page) {
    const result = await invoke(page, 'getContentStats');
    assert.equal(result.ok, true, JSON.stringify(result));
    return result.data;
  }

  await t.test('disabled default emits no statistics and keeps HTML available', async t => {
    const page = await editor(t, { changeDebounceMs: 0 });
    assert.equal((await invoke(page, 'getContentStats')).error.code, 'content_stats_disabled');
    await invoke(page, 'setHtml', ['<p>Default</p>']);
    await page.waitForFunction(() => window.testMessages.some(event => event.type === 'change'));
    assert.deepEqual(await page.evaluate(() => window.testMessages.map(event => event.type)), ['ready', 'change']);
    assert.equal((await invoke(page, 'getHtml')).data, '<p>Default</p>');
  });

  await t.test('initial model text preserves Unicode, block/soft breaks, and list text', async t => {
    const initialHtml = '<h2>한글 <strong>굵게</strong></h2><p>A&amp;B<br>👨‍👩‍👧‍👦é</p>'
      + '<ul><li>First<ul><li>Nested</li></ul></li><li>Last</li></ul>';
    const page = await editor(t, { enableContentStats: true, initialHtml });
    const expected = { text: '한글 굵게\nA&B\n👨‍👩‍👧‍👦é\nFirst\nNested\nLast', isEmpty: false };
    assert.deepEqual(await stats(page), expected);
    assert.deepEqual(await page.evaluate(() => window.testMessages.map(event => event.type)), ['ready', 'contentStats']);
    assert.deepEqual(await page.evaluate(() => window.testMessages.at(-1).data), expected);
    assert.equal((await invoke(page, 'getHtml')).data, initialHtml);
  });

  await t.test('typing, setHtml, and clear update statistics without duplicate formatting events', async t => {
    const page = await editor(t, { enableContentStats: true, changeDebounceMs: 30 });
    await page.locator('.ck-editor__editable').fill('Written 한국어');
    await page.waitForFunction(() => window.testMessages.at(-1)?.data?.text === 'Written 한국어');
    await invoke(page, 'setHtml', ['<p><strong>Written 한국어</strong></p>']);
    await page.waitForFunction(() => window.testMessages.some(event =>
      event.type === 'change' && event.data.html.includes('<strong>')));
    assert.equal(await page.evaluate(() => window.testMessages.filter(event => event.type === 'contentStats').length), 2);
    await invoke(page, 'clear');
    assert.deepEqual(await stats(page), { text: '', isEmpty: true });
    await page.waitForFunction(() => window.testMessages.at(-1)?.data?.isEmpty === true);
  });

  await t.test('current reads include source edits before debounce and use normalized model data', async t => {
    const page = await editor(t, { enableContentStats: true, changeDebounceMs: 10000 });
    await page.locator('.ck-toolbar').getByRole('button', { name: /^Source(?: editing)?$/ }).click();
    await page.evaluate(() => {
      const getData = window.testEditor.getData.bind(window.testEditor);
      window.testHtmlReads = 0;
      window.testEditor.getData = (...args) => {
        window.testHtmlReads++;
        return getData(...args);
      };
    });
    await page.locator('.ck-source-editing-area textarea').fill('<p>Latest &amp; <strong>source</strong><br>🙂</p>');
    assert.deepEqual(await stats(page), { text: 'Latest & source\n🙂', isEmpty: false });
    assert.equal(await page.evaluate(() => window.testMessages.filter(event => event.type === 'contentStats').length), 1);
    await page.locator('.ck-source-editing-area textarea').fill('<p><img src="unsupported.png"></p>');
    assert.deepEqual(await stats(page), { text: '', isEmpty: true });
    assert.equal(await page.evaluate(() => window.testHtmlReads), 0,
      'statistics should synchronize source edits without serializing document HTML');
  });

  await t.test('empty blocks, whitespace, soft breaks, and horizontal rules have distinct empty states', async t => {
    const page = await editor(t, { enableContentStats: true });
    for (const html of ['', '<p></p><p></p>', '<p>&nbsp; &nbsp;</p>', '<p><br><br></p>']) {
      await invoke(page, 'setHtml', [html]);
      assert.equal((await stats(page)).isEmpty, true, html);
    }
    await invoke(page, 'setHtml', ['<hr>']);
    assert.deepEqual(await stats(page), { text: '', isEmpty: false });
    await invoke(page, 'setHtml', ['<p>A</p><p></p><p>B</p>']);
    assert.deepEqual(await stats(page), { text: 'A\n\nB', isEmpty: false });
  });

  await t.test('read-only documents support statistics and disposal cancels pending updates', async t => {
    const page = await editor(t, { enableContentStats: true, readOnly: true, initialHtml: '<p>Read only</p>' });
    assert.deepEqual(await stats(page), { text: 'Read only', isEmpty: false });
    await invoke(page, 'setHtml', ['<p>Pending</p>']);
    await page.evaluate(() => window.ckBridge.destroy());
    assert.equal((await invoke(page, 'getContentStats')).error.code, 'disposed');
    // Wait past the pending change timer to detect late events.
    await page.waitForTimeout(350);
    assert.equal(await page.evaluate(() => window.testMessages.filter(event => event.type === 'contentStats').length), 1);
  });
});
