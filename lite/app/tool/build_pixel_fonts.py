"""Convert the kit's glyphs to Flutter fonts with Python and FontTools 4.61.1."""

import json
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen


def build_font(bitmap, family, output):
    size = 100
    width, height = bitmap['cell']
    advance = bitmap['advance'] * size
    ascent = height * size
    descent = bitmap['lineHeight'] * size - ascent
    glyphs = {'.notdef': TTGlyphPen(None).glyph()}
    mapping = {}
    metrics = {'.notdef': (advance, 0)}

    for character, rows in bitmap['glyphs'].items():
        name = f'uni{ord(character):04X}'
        pen = TTGlyphPen(None)
        leftmost = width
        for row, line in enumerate(rows):
            col = 0
            while col < width:
                if line[col] != '#':
                    col += 1
                    continue
                first = col
                while col < width and line[col] == '#':
                    col += 1
                leftmost = min(leftmost, first)
                left, right = first * size, col * size
                bottom = (height - row - 1) * size
                top = bottom + size
                pen.moveTo((left, bottom))
                pen.lineTo((left, top))
                pen.lineTo((right, top))
                pen.lineTo((right, bottom))
                pen.closePath()
        glyphs[name] = pen.glyph()
        metrics[name] = (advance, leftmost * size if leftmost < width else 0)
        mapping[ord(character)] = name
        if 'A' <= character <= 'Z':
            mapping[ord(character.lower())] = name

    font = FontBuilder(ascent + descent, isTTF=True)
    font.setupGlyphOrder(list(glyphs))
    font.setupCharacterMap(mapping)
    font.setupGlyf(glyphs)
    font.setupHorizontalMetrics(metrics)
    font.setupHorizontalHeader(ascent=ascent, descent=-descent)
    font.setupNameTable({'familyName': family, 'styleName': 'Regular'})
    font.setupOS2(version=4, sTypoAscender=ascent, sTypoDescender=-descent,
                  usWinAscent=ascent, usWinDescent=descent, fsSelection=0xC0)
    font.setupPost()
    font.font.recalcTimestamp = False
    font.font['head'].created = font.font['head'].modified = 3785616000
    font.save(output)


if __name__ == '__main__':
    app = Path(__file__).resolve().parents[1]
    source = app.parent / 'style' / 'fonts.json'
    bitmaps = json.loads(source.read_text(encoding='utf-8'))
    for name in ('3x5', '5x7'):
        family = f'MonitorPixel{name}'
        build_font(bitmaps[name], family, app / 'assets' / 'fonts' / f'{family}.ttf')
