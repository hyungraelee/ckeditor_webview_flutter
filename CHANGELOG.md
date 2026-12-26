## 0.3.2

- Fix drags in automatic-height editors scrolling the surrounding page instead of reaching the editor while a menu or balloon is open, text is selected, or table cells are selected.
- Fix the toolbar and first lines staying hidden on Android after a drag moves the page inside an automatic-height editor.
- Fix `setState() or markNeedsBuild() called during build` errors when a `CkEditorController` listener or `onError` rebuilds the screen while the editor is being added or removed. These callbacks now run after the current build; `CkEditorController.state` still changes immediately.
- Fix the controller staying ready when the editor fails late in initialization. It now enters the error state, so the editor can be retried.

Existing custom `editorAsset` builds do not need to be regenerated for these fixes.

## 0.3.1

- Add optional content statistics through `enableContentStats`, `onContentStatsChanged`, and `CkEditorController.getContentStats()`, providing plain text, Unicode character counts, and empty-content validation, including pending source edits.
- Add optional table insertion and editing through `enableTables`, with row/column controls, headers, cell merge/split, supported table HTML preservation, and horizontal scrolling for wide tables.

Both features are disabled by default, preserving existing editor behavior.
Regenerate custom `editorAsset` builds before enabling either feature. Table/cell
styling, captions, and column resizing are not included.

## 0.3.0

- Add optional content statistics through `enableContentStats`, `onContentStatsChanged`, and `CkEditorController.getContentStats()`, providing plain text, Unicode character counts, and empty-content validation, including pending source edits.
- Add optional table insertion and editing through `enableTables`, with row/column controls, headers, cell merge/split, supported table HTML preservation, and horizontal scrolling for wide tables.

Both features are disabled by default, preserving existing editor behavior.
Regenerate custom `editorAsset` builds before enabling either feature. Table/cell
styling, captions, and column resizing are not included.

## 0.2.0

- Add hyperlink insertion, URL editing, and unlinking through the opt-in `link` toolbar item, with JSON `config.link` settings and HTML link preservation.
- Add opt-in bulleted and numbered lists, including nested list editing with the existing indent/outdent controls and HTML list preservation.
- Fix gesture handling for open link balloons in automatic-height mode.

The default toolbar is unchanged. Add `link`, `bulletedList`, or `numberedList`
to `toolbarItems` to show the new controls. Regenerate custom `editorAsset`
builds after updating the package.

## 0.1.0

Initial release for Android and iOS, requiring Flutter 3.27.0 and Dart 3.6.0 or later.

- Bundle CKEditor 5 41.4.1 as local WebView assets, with offline English UI and optional system-language translations from the official CDN.
- Provide an HTML controller with readiness handling, ordered commands, read-only mode, source editing, recovery snapshots, and error callbacks.
- Support fixed and automatic height, parent scrolling, and caret visibility handling.
- Allow custom toolbar items, JSON feature configuration, CSS, and loading/error UI.
- Offer optional Node.js/npm engine builds with version requests, persistent dependency locks, an asset setup command, and runtime license-key configuration.
- Include an example with sample content, both height modes, custom feature settings/styles, and inline HTML output.
- Preserve GPL-2.0-or-later and third-party notices, with separate versioned sources and offline rebuild tooling for the bundled editor.

Unsupported HTML can be normalized or removed by CKEditor. Image uploads and
General HTML Support are not included; compatibility with a web custom build
requires matching features/settings and HTML round-trip validation.
