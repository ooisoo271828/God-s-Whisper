import csv
rows = list(csv.DictReader(open('data/design/technique_books_design.csv', encoding='utf-8')))
# 每道途每阶段的可用功法数（该阶段及以下）
from collections import defaultdict
path_realm_books = defaultdict(lambda: defaultdict(list))
for r in rows:
    path_realm_books[r['path_name']][int(r['realm_rank'])].append(r['book_name'])

for path in sorted(path_realm_books.keys()):
    print('=== %s ===' % path)
    books_by_rank = path_realm_books[path]
    # 阶段书库：升入 rank 需要的书 = rank 及以下的全部
    for target_rank in range(1, 5):
        pool = []
        for rk in range(1, target_rank + 1):
            pool.extend(books_by_rank.get(rk, []))
        if pool:
            print('  升入 %s: %d 本 (需掌握4-5)' % ({1:'练气',2:'筑基',3:'紫府',4:'?'}[target_rank], len(pool)))
