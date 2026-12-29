import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/services/document_reader.dart';
import 'package:nj_ui_studio/services/excel_reader.dart';
import 'package:nj_ui_studio/services/prompts.dart';

/// In an SRS, struck-through text is a requirement that was removed: the model
/// must never see it. The fixtures were saved by LibreOffice.
Attachment read(String name, Uint8List bytes) => DocumentReader.read(id: 'x', name: name, bytes: bytes);
Attachment fixture(String name) => read(name, File('test/fixtures/$name').readAsBytesSync());

Uint8List zip(Map<String, String> files) {
  final a = Archive();
  files.forEach((name, text) => a.addFile(ArchiveFile.bytes(name, utf8.encode(text))));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

/// Everything of the file that goes to the model as text.
String sent(Attachment a) => [a.text ?? '', for (final p in a.parts) '${p.title}\n${p.text}'].join('\n');

Uint8List word(String body, {String styles = ''}) => zip({
      'word/document.xml': '<w:document xmlns:w="w"><w:body>$body</w:body></w:document>',
      if (styles.isNotEmpty) 'word/styles.xml': '<w:styles xmlns:w="w">$styles</w:styles>',
    });

Uint8List excel({required String cells, String strings = '', String fonts = '<font/><font><strike/></font>', String drawing = ''}) => zip({
      'xl/workbook.xml': '<workbook xmlns:r="r"><sheets><sheet name="One" r:id="r1"/></sheets></workbook>',
      'xl/_rels/workbook.xml.rels': '<Relationships><Relationship Id="r1" Target="worksheets/sheet1.xml"/></Relationships>',
      'xl/styles.xml': '<styleSheet><fonts>$fonts</fonts><cellXfs><xf fontId="0"/><xf fontId="1"/></cellXfs></styleSheet>',
      'xl/sharedStrings.xml': '<sst>$strings</sst>',
      'xl/worksheets/sheet1.xml': '<worksheet xmlns:r="r"><sheetData>$cells</sheetData>${drawing.isEmpty ? '' : '<drawing r:id="d1"/>'}</worksheet>',
      if (drawing.isNotEmpty) 'xl/worksheets/_rels/sheet1.xml.rels': '<Relationships><Relationship Id="d1" Target="../drawings/drawing1.xml"/></Relationships>',
      if (drawing.isNotEmpty) 'xl/drawings/drawing1.xml': '<xdr:wsDr xmlns:xdr="xdr" xmlns:a="a">$drawing</xdr:wsDr>',
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Word: struck words, lines, styles and tracked deletions are left out', () {
    final text = sent(fixture('struck.docx'));
    expect(text, isNot(contains('GONE')));
    expect(text, allOf(contains('Login screen for partners'), contains('Enter mobile and OTP'), contains('KEEPBOLD'), contains('Resend after 30 seconds')));
  });

  test('Word: double strike and moved-away text go, strike switched off stays', () {
    final text = sent(read('a.docx', word(
      '<w:p><w:r><w:rPr><w:dstrike/></w:rPr><w:t>GONE1</w:t></w:r><w:r><w:rPr><w:strike w:val="0"/></w:rPr><w:t>Stays</w:t></w:r></w:p>'
      '<w:p><w:moveFrom><w:r><w:t>GONE2</w:t></w:r></w:moveFrom><w:moveTo><w:r><w:t>Moved here</w:t></w:r></w:moveTo></w:p>'
      '<w:p><w:r><w:rPr><w:rStyle w:val="Child"/></w:rPr><w:t>GONE3</w:t></w:r></w:p>'
      '<w:p><w:ins><w:r><w:t>Added later</w:t></w:r></w:ins></w:p>',
      styles: '<w:style w:styleId="Base"><w:rPr><w:strike/></w:rPr></w:style><w:style w:styleId="Child"><w:basedOn w:val="Base"/></w:style>',
    )));
    expect(text, isNot(contains('GONE')));
    expect(text, allOf(contains('Stays'), contains('Moved here'), contains('Added later')));
  });

  test('Excel: struck cells, numbers, words in a cell and whole tabs are left out', () {
    final a = fixture('struck.xlsx');
    expect(sent(a), allOf(isNot(contains('GONE')), isNot(contains('55501'))));
    expect(a.parts.map((p) => p.title), ['Tab 1 of 1: Login']);
    expect(a.parts.single.text.trim(), 'Field | Type\nMobile | Number only');
  });

  test('Excel: the picture of a tab has no struck text either', () {
    final sheets = ExcelReader.read(File('test/fixtures/struck.xlsx').readAsBytesSync());
    expect(sheets.expand((s) => s.cells.values).map((c) => c.text).join(' '), isNot(contains('GONE')));
  });

  test('Excel: a part of a struck cell that is not struck stays', () {
    final bytes = excel(
      strings: '<si><r><t>GONE1 </t></r><r><rPr><b/></rPr><t>Stays</t></r></si><si><t>GONE2</t></si>',
      cells: '<row r="1"><c r="A1" s="1" t="s"><v>0</v></c><c r="B1" s="1" t="s"><v>1</v></c><c r="C1" s="0" t="s"><v>1</v></c></row>'
          '<row r="2"><c r="A2" s="1" t="inlineStr"><is><t>GONE3</t></is></c><c r="B2" s="1" t="str"><v>GONE4</v></c></row>',
    );
    // The same words are fine in a cell that isn't struck.
    expect(ExcelReader.read(bytes).single.text, 'Stays | GONE2');
  });

  test('Excel: strike switched off is not a strike', () {
    for (final off in ['0', 'false']) {
      final bytes = excel(fonts: '<font/><font><strike val="$off"/></font>', cells: '<row r="1"><c r="A1" s="1"><v>12</v></c></row>');
      expect(ExcelReader.read(bytes).single.text, '12');
    }
  });

  test('Excel: struck words on a drawn shape are left out', () {
    const at = '<xdr:from><xdr:col>0</xdr:col><xdr:row>0</xdr:row></xdr:from><xdr:to><xdr:col>2</xdr:col><xdr:row>2</xdr:row></xdr:to>';
    final bytes = excel(
      cells: '',
      drawing: '<xdr:twoCellAnchor>$at<xdr:sp><xdr:spPr/><xdr:txBody><a:p><a:r><a:rPr strike="sngStrike"/><a:t>GONE </a:t></a:r><a:r><a:rPr strike="noStrike"/><a:t>Start SIP</a:t></a:r></a:p></xdr:txBody></xdr:sp></xdr:twoCellAnchor>',
    );
    expect(ExcelReader.read(bytes).single.text, 'Drawn shapes, top to bottom: [Start SIP]');
  });

  test('PowerPoint: struck words are left out', () {
    final text = sent(read('a.pptx', zip({
      'ppt/slides/slide1.xml': '<p:sld xmlns:p="p" xmlns:a="a"><a:p><a:r><a:rPr strike="dblStrike"/><a:t>GONE</a:t></a:r><a:r><a:rPr strike="noStrike"/><a:t>Dashboard</a:t></a:r></a:p></p:sld>',
    })));
    expect(text, allOf(isNot(contains('GONE')), contains('Dashboard')));
  });

  test('LibreOffice Writer: struck words, styles and tracked deletions are left out', () {
    final text = sent(fixture('struck.odt'));
    expect(text, isNot(contains('GONE')));
    expect(text, allOf(contains('Login screen for partners'), contains('and OTP'), contains('KEEPBOLD'), contains('30 seconds')));
  });

  test('LibreOffice Calc: struck cells and columns are left out', () {
    const strike = '<style:text-properties style:text-line-through-style="solid"/>';
    String cell(String text, [String style = '']) => '<table:table-cell${style.isEmpty ? '' : ' table:style-name="$style"'}><text:p>$text</text:p></table:table-cell>';
    final text = sent(read('a.ods', zip({
      'content.xml': '<office:document-content xmlns:office="o" xmlns:style="s" xmlns:text="t" xmlns:table="tb"><office:automatic-styles>'
          '<style:style style:name="X" style:family="table-cell">$strike</style:style><style:style style:name="N" style:family="table-cell"/><style:style style:name="T1" style:family="text">$strike</style:style></office:automatic-styles>'
          '<table:table><table:shapes><text:p><text:span text:style-name="T1">GONE4</text:span>Start SIP</text:p></table:shapes><table:table-column table:number-columns-repeated="2"/><table:table-column table:default-cell-style-name="X"/>'
          '<table:table-row>${cell('Field')}${cell('GONE1', 'X')}${cell('GONE2')}</table:table-row>'
          '<table:table-row><table:table-cell table:number-columns-repeated="2"/>${cell('Kept', 'N')}</table:table-row>'
          '<table:table-row>${cell('Number <text:span text:style-name="T1">GONE3</text:span>only')}</table:table-row></table:table></office:document-content>',
    })));
    expect(text, isNot(contains('GONE')));
    expect(text, allOf(contains('Field'), contains('Kept'), contains('Number only'), contains('Start SIP')));
  });

  test('Markdown: ~~struck~~ words are left out; code and HTML are not changed', () {
    expect(read('a.md', utf8.encode('Login ~~GONE~~ screen\nwait ~5 s or ~10 s')).text, 'Login screen\nwait ~5 s or ~10 s');
    expect(read('a.html', utf8.encode('<s>Rs 999</s> Rs 799')).text, '<s>Rs 999</s> Rs 799'); // an old price is part of the page
  });

  test('a Word file that isn’t valid XML is still read', () {
    expect(sent(read('a.docx', zip({'word/document.xml': '<w:p><w:r><w:rPr><w:strike/></w:rPr><w:t>Fund</w:t></w:r>'}))), contains('Fund'));
  });

  test('the model is told to leave out what is crossed out in a picture', () {
    for (final p in [Prompts.readSystem, Prompts.planSystem, Prompts.system(profile: null, projectName: null, mobileFirst: true)]) {
      expect(p, contains('crossed out in a picture'));
    }
  });
}
