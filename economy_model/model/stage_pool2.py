import csv
from collections import defaultdict
rows = list(csv.DictReader(open('data/design/technique_books_design.csv', encoding='utf-8')))
# 每道途每阶位的"本阶功法"（覆盖含该阶的册）
# book_name 是册名（含阶位后缀），用 covers 反查：需要系列表而不是册表
# 从 book_id 和 realm_rank 推：book_id 格式 path_系列名_rN
stage_books = defaultdict(lambda: defaultdict(list))
for r in rows:
    path = r['path_name']
    rank = int(r['realm_rank'])
    stage_books[path][rank].append(r['book_name'])

for path in sorted(stage_books.keys()):
    print('=== %s ===' % path)
    for rank in sorted(stage_books[path].keys()):
        books = stage_books[path][rank]
        print('  %s阶: %d 本 -> %s' % ({1:'胎息',2:'练气',3:'筑基',4:'紫府'}[rank], len(books), '、'.join(books[:6])))
