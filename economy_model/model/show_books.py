import csv
rows = list(csv.DictReader(open('data/design/technique_books_design.csv', encoding='utf-8')))
cur = None
for r in rows:
    if r['path_name'] != cur:
        cur = r['path_name']
        print()
        print('=== %s ===' % cur)
    print('  %s (%s)' % (r['book_name'], r['realm_display']))
