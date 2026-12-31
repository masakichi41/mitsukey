#!/usr/bin/env python3
"""幅を超える1行のコメントを、句読点の後で折り返す（使い方: wrap-comments.py <ファイル…>）"""
import re, sys, unicodedata

# 全角は2と数える
LIMIT = 100
LINE = re.compile(r'^( *)(///?!?|//!) (.*)$')
# 表や字下げで整形した行は対象外
SHAPED = re.compile(r'^(\s|[-*|#]|\d+\. )')


def wide(text):
    return sum(2 if unicodedata.east_asian_width(c) in 'WF' else 1 for c in text)


def wrap(text, room):
    out = []
    while wide(text) > room:
        width = next(i for i in range(len(text) + 1) if wide(text[: i + 1]) > room)
        # 句点、読点、空白の順に優先し、短すぎる行は作らない
        for marks in ('。', '、', ' '):
            at = max((text.rfind(m, width // 2, width) for m in marks), default=-1)
            if at >= 0: break
        else: break
        out.append(text[: at + 1].rstrip())
        text = text[at + 1 :].lstrip()
    return out + [text]


for path in sys.argv[1:]:
    old = open(path, encoding='utf-8').read()
    new = []
    for line in old.split('\n'):
        m = LINE.match(line)
        if not m or wide(line) <= LIMIT or SHAPED.match(m[3]):
            new.append(line)
            continue
        head = f'{m[1]}{m[2]} '
        new += [head + t for t in wrap(m[3], LIMIT - wide(head))]
    if new != old.split('\n'): open(path, 'w', encoding='utf-8').write('\n'.join(new))
