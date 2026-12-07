# Atlassian Document Format (ADF) Reference

Source: https://developer.atlassian.com/cloud/jira/platform/apis/document/structure/

ADF is required for rich issue descriptions via Jira REST API v3. The `jira` CLI `-b` flag only supports plain text — use REST API when rich formatting is needed.

## Document wrapper

```json
{"type": "doc", "version": 1, "content": [ ...block nodes... ]}
```

## Block nodes

### Paragraph

```json
{"type": "paragraph", "content": [ ...inline nodes... ]}
```

### Bullet list

```json
{
  "type": "bulletList",
  "content": [
    {"type": "listItem", "content": [
      {"type": "paragraph", "content": [{"type": "text", "text": "item"}]}
    ]}
  ]
}
```

**Gotcha — listItem must contain exactly one block per "bullet line".** A `listItem` whose `content` is a list of *inline* nodes (text/strong/code/link) renders broken: the bullet marker shows on an empty line, and the actual content drops below it unbulleted. Wrap inline nodes in a single `paragraph` first:

```json
// WRONG — bullet marker floats, content appears below unbulleted
{"type": "listItem", "content": [
  {"type": "text", "text": "Pros: ", "marks": [{"type": "strong"}]},
  {"type": "text", "text": "zero infra"}
]}

// RIGHT — inline nodes wrapped in a paragraph
{"type": "listItem", "content": [
  {"type": "paragraph", "content": [
    {"type": "text", "text": "Pros: ", "marks": [{"type": "strong"}]},
    {"type": "text", "text": "zero infra"}
  ]}
]}
```

If a Python helper accepts inline nodes for `listItem`, normalise them into a single paragraph inside the helper. Multiple paragraphs inside one `listItem` are allowed and stack vertically under one bullet marker, but mixing raw inline nodes with paragraphs in the same `content` array is the bug.

### Ordered list

Same structure as bulletList but `"type": "orderedList"`. Same gotcha applies.

### Heading

```json
{"type": "heading", "attrs": {"level": 2}, "content": [{"type": "text", "text": "Title"}]}
```

### Panel (callout)

```json
{
  "type": "panel",
  "attrs": {"panelType": "success"},
  "content": [ ...block nodes (paragraph, bulletList, orderedList, heading)... ]
}
```

Panel types: `info` (blue), `note` (purple), `warning` (yellow), `error` (red), `success` (green).

Allowed children: `paragraph`, `bulletList`, `orderedList`, `heading` (without marks).

### Code block

```json
{"type": "codeBlock", "attrs": {"language": "python"}, "content": [{"type": "text", "text": "code"}]}
```

### Rule (horizontal line)

```json
{"type": "rule"}
```

### Blockquote

```json
{"type": "blockquote", "content": [{"type": "paragraph", "content": [...]}]}
```

### Table

```json
{
  "type": "table",
  "content": [
    {"type": "tableRow", "content": [
      {"type": "tableHeader", "content": [{"type": "paragraph", "content": [{"type": "text", "text": "Header"}]}]},
      {"type": "tableHeader", "content": [{"type": "paragraph", "content": [{"type": "text", "text": "Header 2"}]}]}
    ]},
    {"type": "tableRow", "content": [
      {"type": "tableCell", "content": [{"type": "paragraph", "content": [{"type": "text", "text": "Cell"}]}]},
      {"type": "tableCell", "content": [{"type": "paragraph", "content": [{"type": "text", "text": "Cell 2"}]}]}
    ]}
  ]
}
```

### Media (images / attachments)

Display an attached image inline. Upload the attachment
to the issue first, then reference by attachment ID.

```json
{
  "type": "mediaSingle",
  "attrs": {
    "layout": "center",
    "width": 100,
    "widthType": "percentage"
  },
  "content": [
    {
      "type": "media",
      "attrs": {
        "id": "<attachment-uuid>",
        "type": "file",
        "collection": "jira-<issue-id>",
        "alt": "description",
        "width": 800,
        "height": 400
      }
    }
  ]
}
```

**mediaSingle attrs:**

| Attr | Values | Notes |
|------|--------|-------|
| layout | `center`, `wide`, `full-width`, `wrap-left`, `wrap-right`, `align-start`, `align-end` | Controls image placement |
| width | 1–100 | Percentage of content width |
| widthType | `percentage` | Only supported value |

**media attrs:**

| Attr | Type | Notes |
|------|------|-------|
| id | string | Attachment UUID from upload API response |
| type | `file` or `external` | `file` for attachments, `external` for URLs |
| collection | string | `jira-<issueId>` for Jira issues |
| alt | string | Alt text for accessibility |
| width | int | Pixel width (required for rendering) |
| height | int | Pixel height (required for rendering) |

For `type: "external"`, use `url` attr instead of
`id`/`collection`:

```json
{
  "type": "media",
  "attrs": {
    "type": "external",
    "url": "https://example.com/image.png",
    "alt": "description",
    "width": 800,
    "height": 400
  }
}
```

**Inline image** (within text flow, not block-level):

```json
{"type": "mediaInline", "attrs": {"id": "<attachment-uuid>", "type": "file", "collection": "jira-<issue-id>"}}
```

### Task list (interactive checkboxes)

```json
{
  "type": "taskList",
  "attrs": {"localId": "<uuid>"},
  "content": [
    {
      "type": "taskItem",
      "attrs": {"state": "TODO", "localId": "<uuid>"},
      "content": [{"type": "text", "text": "label"}]
    }
  ]
}
```

- `state`: `"TODO"` (unchecked) or `"DONE"` (checked).
- `localId`: any valid UUID string. Jira UI generates these; API callers can supply their own (e.g. `uuid.uuid4()`).
- Nesting mirrors `bulletList`/`listItem` — `taskList` is the container, `taskItem` is each row.
- `taskItem.content` is optional inline content (text nodes) used as the checkbox label. Omit/empty for a pure boolean cell (e.g. checkbox alone inside a `tableCell`).
- Inside a `tableCell`, wrap the `taskList` directly as the cell content (no enclosing `paragraph`).

**Anti-patterns** — these render as literal characters, NOT interactive checkboxes:

- Text node `"✅"` / `"☐"` / `"[x]"` to fake a checkbox.
- `bulletList` + text when intent is a checkable item — use `taskList`/`taskItem`.

**Rule of thumb:** if the rendered value needs to convey *state* (done/pending, dated, assigned, status), use a structured node — `taskItem`, `date`, `mention`, `status`. Plain text is for prose only.

## Inline nodes

- `text` — `{"type": "text", "text": "hello", "marks": [...]}`
- `hardBreak` — `{"type": "hardBreak"}`
- `mention` — `{"type": "mention", "attrs": {"id": "account-id", "text": "@Name"}}`
- `emoji` — `{"type": "emoji", "attrs": {"shortName": ":thumbsup:"}}`
- `inlineCard` — `{"type": "inlineCard", "attrs": {"url": "https://..."}}`
- `status` — `{"type": "status", "attrs": {"text": "IN PROGRESS", "color": "blue"}}`
- `date` — `{"type": "date", "attrs": {"timestamp": "1748736000000"}}` — `timestamp` is unix epoch in **milliseconds as a string**. Renders as an inline date pill (e.g. "Jun 1, 2026"). Inline only — must sit inside a `paragraph` `content` array (or other inline-accepting container), never at the block level.

## ADF is not markdown

ADF is a structural format. The renderer does **not** parse markdown inside text nodes. Backticks, asterisks, and `\n` characters render literally. To get formatted output, you must split the string into multiple text nodes and apply marks.

**Wrong** — backticks render as literal characters, `\n` renders as a space:

```json
{"type": "paragraph", "content": [
  {"type": "text", "text": "Add `shared/auth.py` with `resolve_caller_firm_id()`\n- and tests"}
]}
```

**Right** — split into separate text nodes; use a new `paragraph` or `hardBreak` for line breaks:

```json
{"type": "paragraph", "content": [
  {"type": "text", "text": "Add "},
  {"type": "text", "text": "shared/auth.py", "marks": [{"type": "code"}]},
  {"type": "text", "text": " with "},
  {"type": "text", "text": "resolve_caller_firm_id()", "marks": [{"type": "code"}]},
  {"type": "hardBreak"},
  {"type": "text", "text": "and tests"}
]}
```

When generating ADF programmatically from markdown-like input (release notes, bullet lists with code spans), write a small splitter that walks the string, emits a plain text node for non-backtick runs, and emits a code-marked text node for each `` `...` `` span. Never paste markdown straight into a `text` field.

## Cross-referencing JIRA tickets — always use `inlineCard`

**Never embed a JIRA key as a plain `text` node.** `{"type":"text","text":"PROJ-123"}` renders as literal text — readers cannot click through, hover previews don't appear, and downstream consumers must expand each key by hand. Use `inlineCard` instead. JIRA's smart-link service renders the lightning icon, key, summary, and live status pill from the URL alone — you do not supply any of that data.

**Right** — clickable, hover-previewable, status-aware reference:

```json
{"type": "inlineCard", "attrs": {"url": "$CC_JIRA_SERVER/browse/PROJ-123"}}
```

The full ticket URL is required; the bare key alone does not work. JIRA assigns `localId` on save — don't supply it.

When mixing with prose, split the surrounding paragraph into multiple inline children:

```json
{"type": "paragraph", "content": [
  {"type": "text", "text": "See "},
  {"type": "inlineCard", "attrs": {"url": "$CC_JIRA_SERVER/browse/PROJ-123"}},
  {"type": "text", "text": " for prior art."}
]}
```

This applies to JIRA keys and Confluence page URLs. For arbitrary non-Atlassian URLs prefer a `link` mark on a text node — `inlineCard` renders blank or oddly for targets the smart-link service doesn't recognise.

**The same rule applies when editing.** If you fetch an existing description that has plain-text keys (legacy content, hand-written tickets, prior agent output), upgrade them to `inlineCard` nodes as part of the edit.

## Marks (text formatting)

Apply via `"marks"` array on text nodes:

| Mark | JSON |
|------|------|
| Bold | `{"type": "strong"}` |
| Italic | `{"type": "em"}` |
| Code | `{"type": "code"}` |
| Strike | `{"type": "strike"}` |
| Underline | `{"type": "underline"}` |
| Link | `{"type": "link", "attrs": {"href": "https://..."}}` |
| Color | `{"type": "textColor", "attrs": {"color": "#ff0000"}}` |
| Subscript | `{"type": "subsup", "attrs": {"type": "sub"}}` |
| Superscript | `{"type": "subsup", "attrs": {"type": "sup"}}` |

Combine marks: `"marks": [{"type": "strong"}, {"type": "code"}]`

## Common pattern: Schematic

A text picture of the thing the ticket is about (the **Picture** block of `styles.md`): a `codeBlock` with language `text`, so Jira shows it in a fixed-width font and keeps every space. One line of plain text may follow it, to say what to look at.

```json
{"type": "paragraph", "content": [{"type": "text", "text": "Picture:", "marks": [{"type": "strong"}]}]},
{"type": "codeBlock", "attrs": {"language": "text"}, "content": [{"type": "text", "text":
"TODAY                         WANTED\n\n[checkout] --> [orders db]     [checkout] --> [orders db]\n                   ^                              ^\n[webhook] ---------+  no row:   [webhook] ---------+  no row:\n                      dropped                        retry queue"}]},
{"type": "paragraph", "content": [{"type": "text", "text": "The webhook can land before the order row exists."}]}
```

- The whole picture is ONE text node. Line breaks are real newline characters inside it (`\n` in the JSON string); a `codeBlock` takes no marks and no `hardBreak`.
- Build the picture as a normal multi-line string in the script and let `json.dumps` escape it. Never hand-escape.
- ASCII only, 60 columns at most. Tabs break the alignment: spaces only.
- A before-and-after of the same properties of several things is an ADF `table` (see Table), not a schematic.

## Common pattern: Acceptance Criteria

Green success panel with bold header + bullet list:

```json
{
  "type": "panel",
  "attrs": {"panelType": "success"},
  "content": [
    {"type": "paragraph", "content": [
      {"type": "text", "text": "Acceptance criteria:", "marks": [{"type": "strong"}]}
    ]},
    {
      "type": "bulletList",
      "content": [
        {"type": "listItem", "content": [{"type": "paragraph", "content": [
          {"type": "text", "text": "First criterion"}
        ]}]},
        {"type": "listItem", "content": [{"type": "paragraph", "content": [
          {"type": "text", "text": "Second criterion"}
        ]}]}
      ]
    }
  ]
}
```
