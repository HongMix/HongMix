#!/usr/bin/env python3
"""Writes a small two-sheet .xlsx (shared strings, numbers, a time and a date cell, a gap) for the data source test."""
import sys, zipfile
out = sys.argv[1]
files = {
 "[Content_Types].xml": '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>',
 "xl/workbook.xml": '<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
   'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>'
   '<sheet name="Uitslagen" sheetId="1" r:id="rId1"/><sheet name="Programma" sheetId="2" r:id="rId2"/>'
   '<sheet name="Tijden" sheetId="3" r:id="rId3"/></sheets></workbook>',
 "xl/_rels/workbook.xml.rels": '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
   '<Relationship Id="rId1" Target="worksheets/sheet1.xml" Type="ws"/><Relationship Id="rId2" Target="worksheets/sheet2.xml" Type="ws"/>'
   '<Relationship Id="rId3" Target="worksheets/sheet3.xml" Type="ws"/></Relationships>',
 "xl/sharedStrings.xml": '<?xml version="1.0"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
   '<si><t>Naam</t></si><si><t>Punten</t></si><si><r><t>Anna </t></r><r><t>de Vries</t></r></si><si><t>Bram</t></si>'
   '<si><t>Tijd</t></si><si><t>Onderdeel</t></si><si><t>Dressuur</t></si></sst>',
 "xl/styles.xml": '<?xml version="1.0"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
   '<numFmts count="4"><numFmt numFmtId="164" formatCode="hh:mm"/><numFmt numFmtId="165" formatCode="h:mm:ss;@"/>'
   '<numFmt numFmtId="166" formatCode="[h]:mm:ss"/><numFmt numFmtId="167" formatCode="mm:ss.00"/></numFmts>'
   '<cellXfs count="9"><xf numFmtId="0"/><xf numFmtId="164"/><xf numFmtId="14"/><xf numFmtId="165"/><xf numFmtId="45"/>'
   '<xf numFmtId="166"/><xf numFmtId="167"/><xf numFmtId="20"/><xf numFmtId="19"/></cellXfs></styleSheet>',
 "xl/worksheets/sheet1.xml": '<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'
   '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>'
   '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>72.5</v></c></row>'
   '<row r="3"><c r="A3" t="s"><v>3</v></c><c r="C3"><v>0.30000000000000004</v></c></row>'
   '</sheetData></worksheet>',
 "xl/worksheets/sheet2.xml": '<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'
   '<row r="1"><c r="A1" t="s"><v>4</v></c><c r="B1" t="s"><v>5</v></c><c r="C1" t="inlineStr"><is><t>Datum</t></is></c></row>'
   '<row r="2"><c r="A2" s="1"><v>0.5833333333333334</v></c><c r="B2" t="s"><v>6</v></c><c r="C2" s="2"><v>46353</v></c></row>'
   '</sheetData></worksheet>',
 "xl/worksheets/sheet3.xml": '<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'
   # h:mm:ss, mm:ss, [h]:mm:ss (25 h 0 m 5 s), mm:ss.00, h:mm, h:mm:ss AM/PM
   '<row r="1"><c r="A1" s="3"><v>0.5833564814814815</v></c><c r="B1" s="4"><v>0.0009606481481481481</v></c>'
   '<c r="C1" s="5"><v>1.0417245370370371</v></c><c r="D1" s="6"><v>0.000966435185185185</v></c>'
   '<c r="E1" s="7"><v>0.05763888888888889</v></c><c r="F1" s="8"><v>0.5833564814814815</v></c></row>'
   '</sheetData></worksheet>',
}
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for name, body in files.items():
        z.writestr(name, body)
