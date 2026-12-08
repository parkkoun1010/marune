"""Rebuilds MaruBuri-SemiBold.woff with the characters of the landing page and the app's display headings.
Run it after changing either source. Needs fontTools.

    python3 subset-maruburi.py [path to MaruBuri-SemiBold.otf]

The source defaults to the app's copy in this repository. MaruBuri is NAVER's, under the SIL Open Font License 1.1
(MaruBuri-LICENSE.txt); it names no reserved font name, so the subset keeps its name.
"""
import html
import os
import re
import sys

from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '../../../ios/MaruneAppResources/Fonts/MaruBuri/MaruBuri-SemiBold.otf')

page = open(os.path.join(HERE, '../../index.html'), encoding='utf-8').read()
text = html.unescape(re.sub(r'<[^>]+>', ' ', page))
app_headings = '평소의 시간을 지키는 한 주 관리 년월일 월요일화수목금토일 –'
chars = set(text + app_headings) | {chr(c) for c in range(0x20, 0x7F)}

options = Options()
options.flavor = 'woff'
options.layout_features = ['*']
options.name_IDs = ['*']
font = TTFont(SOURCE)
subsetter = Subsetter(options)
subsetter.populate(text=''.join(sorted(chars)))
subsetter.subset(font)
font.flavor = 'woff'
out = os.path.join(HERE, 'MaruBuri-SemiBold.woff')
font.save(out)
print(f'{out}: {len(chars)} characters, {os.path.getsize(out)} bytes')
