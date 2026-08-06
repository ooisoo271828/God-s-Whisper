# Batch 2A — deterministic technique-book candidate generator

## Objective

Implement the first independently testable slice of increment batch 2A: convert the two confirmed design CSVs into deterministic, validated candidate CSVs for later batch 2B import. Do not edit formal runtime tables or `data_manifest.json`.

Create exactly:

- `tools/generate_batch2_books.ps1`
- `tools/test_batch2_books_generator.ps1`

Return a complete unified diff for these two new files. The workspace is read-only; do not attempt edits.

## Authoritative inputs

- `data/design/technique_books_design.csv` — 124 design rows.
- `data/design/stage_book_pools.csv` — 120 entries in 12 pools.
- `data/tables/paths.csv` — valid path IDs and max realms.
- `data/tables/realms.csv` — realm rank to realm ID mapping.
- Project definition IDs must match `^[a-z][a-z0-9_]*$`, have no leading/trailing/double underscore, and be at most 96 characters.

The design `book_id` values contain Chinese and are not legal runtime definition IDs. Do not transliterate or depend on locale sorting. For each design row, compute SHA-256 over the UTF-8 bytes of the exact source `book_id`, use the first 16 lowercase hexadecimal characters as the stable token, and generate:

- `technique_b2_<token>`
- `chapter_b2_<token>_1`
- `item_book_b2_<token>`

Validate generated-ID uniqueness and retain the source ID/name in an audit map.

## Generator interface

Windows PowerShell 5.1 compatible and PowerShell 7 compatible. Use strict validation, UTF-8 without BOM, LF endings, RFC 4180 CSV escaping, and deterministic input-row order. Parameters should default to repository inputs/output derived from the script location, while allowing every input and output path to be overridden for tests:

- `BookDesignPath`
- `StagePoolPath`
- `PathsPath`
- `RealmsPath`
- `OutputDirectory` (default `data/generated/batch2`)

Write these five candidate files atomically enough that validation finishes before final files replace prior outputs:

1. `technique_definitions.csv`
   - formal-compatible columns: `technique_id,display_name,realm_id,compatible_path_ids,chapter_count,sort_order`
   - one technique per design book; `chapter_count=1`.
   - shared books use all six valid path IDs in `paths.csv` order joined by `|`; path books use their one path ID.
2. `technique_chapters.csv`
   - formal-compatible columns: `chapter_id,technique_id,volume_index,chapter_index,display_name,sort_order`
   - one chapter per technique; volume/chapter index both 1.
3. `item_definitions.csv`
   - formal-compatible columns: `item_id,display_name,item_category,is_stackable,max_stack,container_capacity,content_chapter_ids,description`
   - `item_category=technique_manual`, non-stackable, max stack 1, container 0, one generated chapter ID.
4. `stage_book_pool_entries.csv`
   - columns: `pool_id,path_id,target_realm_id,pool_index,book_item_id,technique_id,origin,sort_order`
   - `pool_id=pool_b2_<path suffix>_r<target rank>`.
5. `book_id_map.csv`
   - columns: `source_book_id,source_book_name,path_id,realm_id,origin,technique_id,chapter_id,book_item_id,sort_order`.

Use source input row order for candidate `sort_order`, starting at 1000 and increasing by 10. Pool entry sort order is `pool_index * 10`.

## Required validation

Before writing final outputs, reject with a clear nonzero failure if any rule fails:

- exact required input columns; no empty required values;
- exactly 124 unique source book IDs and names;
- every path/realm reference exists; shared rows use `path_id=shared` and `origin=shared`; non-shared rows use a real path and `origin=path`;
- realm display matches the referenced realm rank/display name;
- generated IDs are legal and unique;
- every stage-pool book name resolves to exactly one design row;
- exactly 12 unique pools and 120 entries;
- every pool has indices exactly 1..10, no duplicate book, target realm matches every book realm;
- every pool has exactly 6 books from its own path and 4 shared books;
- all generated pool item/technique references resolve;
- output order and bytes are identical for identical inputs.

Do not parse Markdown and do not invent material data in this slice.

## Offline test

`tools/test_batch2_books_generator.ps1` must consume no model and must not modify repository data. It should:

- create one exact disposable directory under system TEMP and verify it is below TEMP before cleanup;
- run the generator twice into separate directories and compare SHA-256 for every output;
- assert output row counts 124/124/124/124/120;
- assert ID legality/uniqueness and all technique/chapter/item/pool references;
- assert 12 pools, each 10 rows with 6+4 and indices 1..10;
- create a corrupted copied stage-pool input and assert the generator rejects it;
- parse under Windows PowerShell 5.1 and return nonzero on any assertion failure;
- print a concise PASS line and assertion count.

## Constraints

- Do not modify any existing file.
- Do not touch current uncommitted code or documents.
- Do not update manifest, formal tables, Godot runtime, save schema, hash version, or documentation.
- Do not stage or commit.
