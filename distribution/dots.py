"""Regenerate the original 5×7 display face with fontTools."""
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
rows = dict(zip('0123456789:REC ',[
 [14,17,19,21,25,17,14],[4,12,4,4,4,4,14],[14,17,1,2,4,8,31],
 [30,1,1,14,1,1,30],[2,6,10,18,31,2,2],[31,16,16,30,1,1,30],
 [14,16,16,30,17,17,14],[31,1,2,4,8,8,8],[14,17,17,14,17,17,14],
 [14,17,17,15,1,1,14],[0,4,4,0,4,4,0],[30,17,17,30,20,18,17],
 [31,16,16,30,16,16,31],[15,16,16,16,16,16,15],[]]))
fb=FontBuilder(1000,isTTF=True)
glyphs={'.notdef':TTGlyphPen(None).glyph()}
metrics={'.notdef':(600,0)}
mapping={}
for c,pattern in rows.items():
 p=TTGlyphPen(None)
 for j,row in enumerate(pattern):
  for k in range(5):
   if row & (16>>k):
    x,y=80+(k-(2 if c==':' else 0))*112,52+(6-j)*112
    p.moveTo((x+44,y))
    for a,b,d,e in [(44,-44,0,-44),(-44,-44,-44,0),(-44,44,0,44),(44,44,44,0)]:
     p.qCurveTo((x+a,y+b),(x+d,y+e))
    p.closePath()
 name='uni%04X'%ord(c)
 mapping[ord(c)]=name
 glyphs[name]=p.glyph()
 metrics[name]=(240 if c==':' else 608,36)
fb.setupGlyphOrder(list(glyphs))
fb.setupCharacterMap(mapping)
fb.setupGlyf(glyphs)
fb.setupHorizontalMetrics(metrics)
fb.setupHorizontalHeader(ascent=880,descent=-120)
fb.setupNameTable(dict(familyName='Ghost Dots',styleName='Regular',psName='GhostDots-Regular',fullName='Ghost Dots Regular'))
fb.setupOS2(sTypoAscender=880,sTypoDescender=-120,usWinAscent=880,usWinDescent=120)
fb.setupPost()
fb.save('resources/ui/GhostDots.ttf')
