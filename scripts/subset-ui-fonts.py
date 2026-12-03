#!/usr/bin/env python3
"""Regenerate committed UI fonts: python3 -m pip install fonttools==4.69.1."""
from pathlib import Path
from fontTools import subset
from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parent.parent
# Keep every interface character plus Latin and common punctuation. Project data
# outside this set falls back to the original, complete NotoSansSC family.
text = ''.join(path.read_text() for path in sorted((ROOT / 'lib').rglob('*.dart')))
codepoints = set(map(ord, text)) | set(range(0x20, 0x250)) | set(range(0x2000, 0x2070))
for weight in ('Regular', 'Bold'):
    font = TTFont(ROOT / f'assets/fonts/NotoSansSC-{weight}.otf', recalcTimestamp=False)
    options = subset.Options()
    options.recalc_timestamp = False
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(unicodes=codepoints)
    subsetter.subset(font)
    # Use a distinct family name for the modified font, retaining its license.
    names = {1: 'ProjectViewer UI', 2: weight, 3: f'ProjectViewerUI-{weight}',
             4: f'ProjectViewer UI {weight}', 6: f'ProjectViewerUI-{weight}'}
    for record in font['name'].names:
        if record.nameID in names:
            record.string = names[record.nameID].encode(record.getEncoding())
    cff = font['CFF '].cff
    cff.fontNames = [f'ProjectViewerUI-{weight}']
    cff.topDictIndex[0].FamilyName = 'ProjectViewer UI'
    cff.topDictIndex[0].FullName = f'ProjectViewer UI {weight}'
    output = ROOT / f'assets/fonts/ProjectViewerUI-{weight}.otf'
    font.save(output)
    print(f'{output.name}: {output.stat().st_size:,} bytes')
