"""Subsets the bundled fonts to the characters the workbench uses and fills their gaps.

Run from app/:  python tool/subset_fonts.py   (needs fontTools: pip install fonttools)

The full upstream fonts are read from git (SOURCE_REV), except BodoniModa-Italic,
which is kept in assets/fonts and augmented in place. A wider range only needs a new
entry in RANGES. The optical-size axis is pinned to its default, which is what Flutter
renders anyway (nothing sets 'opsz'); the weight axis stays.

On the web Flutter fetches missing glyphs from fonts.gstatic.com, which the CSP blocks, so
every character used in lib/ and assets/ (and the key symbols in KEYS) must be in each font.
⌃ is a composite of the font's own ^, so it follows the weight axis. Other gaps are copied,
scaled to the font, from Noto Sans Math, Noto Sans Symbols 2 (OFL, see Noto-OFL.txt) and
Victor Mono at weight 400.
"""

import io
import subprocess
import sys
import urllib.request
from pathlib import Path

from fontTools import subset
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont
from fontTools.ttLib.tables._g_l_y_f import GlyphComponent
from fontTools.varLib import instancer

SOURCE_REV = '7ecaa7b'
FONTS = ['VictorMono', 'Newsreader', 'Newsreader-Italic', 'BodoniModa']
NOTO = 'https://github.com/google/fonts/raw/main/ofl/'
DONORS = [
    NOTO + 'notosansmath/NotoSansMath-Regular.ttf',
    NOTO + 'notosanssymbols2/NotoSansSymbols2-Regular.ttf',
]

RANGES = [
    (0x0020, 0x007E),  # Basic Latin
    (0x00A0, 0x017F),  # Latin-1, Latin Extended-A
    (0x0300, 0x036F),  # combining marks
    (0x0370, 0x03FF),  # Greek
    (0x2000, 0x206F),  # punctuation
    (0x2070, 0x209F),  # super- and subscripts (ₜ)
    (0x20AC, 0x20AC),  # €
    (0x2100, 0x214F),  # letterlike
    (0x2190, 0x21FF),  # arrows (⇒ ⇧)
    (0x2200, 0x22FF),  # mathematical operators (− ∅ ∞)
    (0x2300, 0x23FF),  # technical (⌘ ⌥ ⏎)
    (0x25A0, 0x25FF),  # geometric shapes (▾ ◠)
    (0xFFFD, 0xFFFD),
]
CARET = 0x2303
KEYS = [CARET, 0x2318, 0x2325, 0x21E7, 0x232B, 0x2326, 0x23CE, 0x2190, 0x2191, 0x2192, 0x2193]
TEXT_FILES = ['lib/**/*.dart', 'assets/**/*.json', 'assets/**/*.isn']

APP = Path(__file__).resolve().parent.parent
FONT_DIR = APP / 'assets' / 'fonts'


def needed():
    """Every character the app writes, plus the key symbols."""
    chars = set(KEYS)
    for pattern in TEXT_FILES:
        for path in APP.glob(pattern):
            chars.update(ord(c) for c in path.read_text(encoding='utf-8') if ord(c) > 0x7E)
    return chars


def source_font(name):
    data = subprocess.run(['git', 'show', f'{SOURCE_REV}:app/assets/fonts/{name}.ttf'],
                          cwd=APP, check=True, capture_output=True).stdout
    font = TTFont(io.BytesIO(data))
    pinned = {a.axisTag: None for a in font['fvar'].axes if a.axisTag != 'wght'}
    if not pinned:
        return font
    buffer = io.BytesIO()
    instancer.instantiateVariableFont(font, pinned).save(buffer)
    return TTFont(io.BytesIO(buffer.getvalue()))


def donors():
    fonts = []
    for url in DONORS:
        cache = APP / 'build' / 'font-src' / url.rsplit('/', 1)[1]
        if not cache.exists():
            cache.parent.mkdir(parents=True, exist_ok=True)
            cache.write_bytes(urllib.request.urlopen(url).read())
        fonts.append(TTFont(cache))
    return fonts + [instancer.instantiateVariableFont(source_font('VictorMono'), {'wght': 400})]


def add_glyph(font, code, glyph, advance):
    name = f'uni{code:04X}'
    if name in font.getGlyphOrder():
        name += '.isn'
    font.setGlyphOrder(font.getGlyphOrder() + [name])
    glyf = font['glyf']
    glyf.glyphOrder = font.getGlyphOrder()
    glyf.glyphs[name] = glyph
    glyph.recalcBounds(glyf)
    font['hmtx'][name] = (advance, getattr(glyph, 'xMin', 0))
    for table in font['cmap'].tables:
        if table.isUnicode():
            table.cmap[code] = name
    if 'gvar' in font:
        font['gvar'].variations[name] = []


def fill_gaps(font, donor_fonts):
    """Adds the needed characters the font lacks; returns those no donor has."""
    cmap = font.getBestCmap()
    if CARET not in cmap:
        caret = TTGlyphPen(None).glyph()
        component = GlyphComponent()
        component.glyphName, component.x, component.y, component.flags = cmap[ord('^')], 0, 0, 0x4
        caret.numberOfContours, caret.components = -1, [component]
        add_glyph(font, CARET, caret, font['hmtx'][cmap[ord('^')]][0])

    mono = font['post'].isFixedPitch or font['OS/2'].panose.bProportion == 9
    cell = font['hmtx'][cmap[ord('0')]][0] if mono else None
    unfilled = []
    for code in sorted(needed() - set(font.getBestCmap())):
        donor = next((d for d in donor_fonts if code in d.getBestCmap()), None)
        if donor is None:
            unfilled.append(code)
            continue
        name = donor.getBestCmap()[code]
        size = font['head'].unitsPerEm / donor['head'].unitsPerEm
        width = donor['hmtx'][name][0] * size
        if cell and width > cell:
            size *= cell / width
        advance = round(cell or width)
        shift = (advance - donor['hmtx'][name][0] * size) / 2
        glyphs = donor.getGlyphSet()
        outline = DecomposingRecordingPen(glyphs)
        glyphs[name].draw(outline)
        pen = TTGlyphPen(None)
        outline.replay(TransformPen(pen, (size, 0, 0, size, shift, 0)))
        add_glyph(font, code, pen.glyph(), advance)
    # HVAR maps advances by glyph index; without it, advances vary through gvar as before.
    if 'HVAR' in font:
        del font['HVAR']
    font['maxp'].recalc(font)
    return unfilled


def main():
    codes = {c for lo, hi in RANGES for c in range(lo, hi + 1)} | needed()
    donor_fonts = donors()
    options = subset.Options()
    options.layout_features = ['*']
    options.name_IDs = ['*']
    options.notdef_outline = True
    options.hinting = False
    options.glyph_names = False
    for name in FONTS:
        font = source_font(name)
        before = len(font.getGlyphOrder())
        subsetter = subset.Subsetter(options)
        subsetter.populate(unicodes=codes)
        subsetter.subset(font)
        unfilled = fill_gaps(font, donor_fonts)
        path = FONT_DIR / f'{name}.ttf'
        font.save(path)
        print(f'{name}: {before} → {len(font.getGlyphOrder())} glyphs, {path.stat().st_size:,} bytes'
              + (f'; no donor for {"".join(map(chr, unfilled))}' if unfilled else ''))
    italic_path = FONT_DIR / 'BodoniModa-Italic.ttf'
    italic = TTFont(italic_path)
    if 'gvar' in italic:
        _ = italic['gvar']
    unfilled = fill_gaps(italic, donor_fonts)
    italic.save(italic_path)
    print(f'BodoniModa-Italic: {len(italic.getGlyphOrder())} glyphs, {italic_path.stat().st_size:,} bytes'
          + (f'; no donor for {"".join(map(chr, unfilled))}' if unfilled else ''))


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    main()
