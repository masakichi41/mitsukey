# クラッシュログのスタックトレースを、行番号付きで表示する
# 使い方: python3 scripts/crash.py <記録.ips> [dSYM のフォルダ]
# dSYM を省略した場合は release/<バージョン>/dSYM を使う
import json, os, subprocess, sys
head, body = open(sys.argv[1], encoding='utf-8').read().split('\n', 1)
head, d = json.loads(head), json.loads(body)
symbols = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '../release', head['app_version'], 'dSYM')
print(head['app_name'], head['app_version'], '/', head['os_version'], '/', d.get('modelCode'), '/', d['exception'].get('signal') or d['exception'].get('type'), d.get('asi') or '')
for i, f in enumerate(next(t for t in d['threads'] if t.get('triggered'))['frames']):
    image = d['usedImages'][f['imageIndex']]
    name, where = image.get('name', '?'), f.get('symbol', hex(f['imageOffset']))
    dwarf = f'{symbols}/{name}.dSYM/Contents/Resources/DWARF/{name}'
    if os.path.exists(dwarf):
        # 2つ目以降は戻り先のアドレスのため、1つ手前を調べないと次の行になる
        at = image['base'] + f['imageOffset'] - (i > 0)
        where = subprocess.run(['atos', '-i', '-o', dwarf, '-arch', 'arm64', '-l', hex(image['base']), hex(at)], capture_output=True, text=True).stdout.strip().replace('\n', '\n' + ' ' * 28)
    print(f'{i:3} {name[:23]:23} {where}')
