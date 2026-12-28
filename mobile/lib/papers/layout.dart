import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

typedef RowData = Map<String, dynamic>;

const kinds = [
  'Choice',
  'Short answer',
  'Numerical',
  'Essay',
  'Mathematical working',
];

const subjects = [
  'Mathematics',
  'Physics',
  'Chemistry',
  'Biology',
  'Computer science',
];

final _tokenRe = RegExp(r'^[a-f0-9]{32}$');

/// Encodes student name, student ID, exam ID, page index, and unique token
/// into a compact JSON QR payload printed on every page of a student's paper.
String encodePageQr({
  required int paperId,
  required int page,
  required String studentCode,
  required String fullName,
  required String token,
}) {
  final trimmedName = fullName.trim();
  final safeName = trimmedName.length > 60 ? trimmedName.substring(0, 60) : trimmedName;
  return jsonEncode({
    'v': 1,
    'p': paperId,
    'pg': page,
    'id': studentCode.trim(),
    'name': safeName,
    't': token,
  });
}

/// Parses and validates a decoded QR string from a SmartGrade exam page.
RowData parsePageQr(String raw) {
  final dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    throw const FormatException('Unrecognized QR code on page.');
  }
  if (decoded is! Map) {
    throw const FormatException('Invalid QR code format.');
  }
  final v = decoded['v'];
  final paper = decoded['p'];
  final page = decoded['pg'];
  final id = decoded['id'];
  final name = decoded['name'];
  final token = decoded['t'];
  if (v != 1 ||
      paper is! int ||
      page is! int ||
      page < 0 ||
      id is! String ||
      id.trim().isEmpty ||
      name is! String ||
      name.trim().isEmpty ||
      token is! String ||
      !_tokenRe.hasMatch(token)) {
    throw const FormatException('Invalid SmartGrade QR payload.');
  }
  return {
    'v': 1,
    'p': paper,
    'pg': page,
    'id': id.trim(),
    'name': name.trim(),
    't': token,
  };
}

String sanitizeSlug(String value, {int maxLength = 32}) {
  final cleaned = value
      .trim()
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (cleaned.isEmpty) {
    return 'item';
  }
  return cleaned.length > maxLength ? cleaned.substring(0, maxLength) : cleaned;
}

String studentPdfFilename(String examTitle, String studentCode, String fullName) {
  final code = sanitizeSlug(studentCode, maxLength: 24);
  final name = sanitizeSlug(fullName, maxLength: 28);
  final title = sanitizeSlug(examTitle, maxLength: 28);
  return '${code}_${name}_$title.pdf';
}

void validate(RowData q) {
  final options = q['options'] as List;
  final rubric = q['rubric'] as List;
  final marks = q['marks'] as int;
  if (!kinds.contains(q['kind']) ||
      marks < 1 ||
      marks > 100 ||
      (q['prompt'] as String).trim().isEmpty ||
      (q['prompt'] as String).length > 480 ||
      (q['answer'] as String).trim().isEmpty ||
      (q['answer'] as String).length > 500) {
    throw const FormatException('Provide a question, answer and 1–100 marks.');
  }
  if (q['kind'] == 'Choice') {
    if (options.length < 2 ||
        options.length > 4 ||
        options.any((o) => (o as String).trim().isEmpty || o.length > 60) ||
        !('ABCD'.substring(0, options.length).split('').contains(q['answer']))) {
      throw const FormatException(
          'Enter 2–4 options of up to 60 characters and one correct letter.');
    }
  } else if (rubric.isEmpty ||
      rubric.length > 10 ||
      rubric.any((r) =>
          (r['points'] as int) <= 0 ||
          (r['label'] as String).trim().isEmpty ||
          (r['label'] as String).length > 120) ||
      rubric.fold<int>(0, (n, r) => n + (r['points'] as int)) != marks) {
    throw const FormatException(
        'Use 1–10 rubric criteria with positive points adding up to the marks.');
  }
}

List<String> lines(String text, [int width = 68]) {
  final result = <String>[];
  for (var line in text.split('\n')) {
    while (line.length > width) {
      var n = line.lastIndexOf(' ', width);
      if (n < width ~/ 2) {
        n = width;
      }
      result.add(line.substring(0, n));
      line = line.substring(n).trimLeft();
    }
    result.add(line);
  }
  return result;
}

// A4 points measured from top left (595 x 842). PaperReader uses 3 px/pt (1785 x 2526).
List<List<RowData>> paginate(List<RowData> questions) {
  final pages = <List<RowData>>[[]];
  int y = 128;
  void next() {
    pages.add([]);
    y = 128;
  }

  for (var i = 0; i < questions.length; i++) {
    final q = questions[i];
    validate(q);
    final options = q['options'] as List;
    final prompt = lines('${i + 1}. ${q["prompt"]}  [${q["marks"]} marks]');
    final h = prompt.length * 16 + 12;
    final height = switch (q['kind']) {
      'Choice' => options.length * 30,
      'Short answer' => 104,
      'Numerical' => 160,
      _ => 440,
    };
    if (h + height > 650) {
      throw const FormatException(
          'Shorten the question or remove extra line breaks.');
    }
    if (y + h + height > 785) {
      next();
    }
    pages.last.add({
      'q': i,
      'top': y,
      'lines': prompt,
      'y': y + h,
      'height': height,
      'choices': options.length,
    });
    y += h + height + 22;
    if (q['kind'] == 'Essay' || q['kind'] == 'Mathematical working') {
      final extraPages = (q['extra'] as int?) ?? 0;
      for (int j = 0; j < extraPages; j++) {
        next();
        pages.last.add({
          'q': i,
          'top': 128,
          'lines': ['${i + 1}. Continued'],
          'y': 156,
          'height': 620,
          'choices': 0,
        });
        y = 800;
      }
    }
  }
  return pages;
}

Future<Uint8List> renderPaper(
  String title,
  List questions,
  List pages,
  List copies, {
  bool key = false,
}) async {
  final pdf = pw.Document();
  final fonts = <pw.Font>[];
  for (final name in [
    'DroidSansMono',
    'Roboto-Regular',
    'NotoSansMath-Regular',
    'NotoSansSymbols-Regular',
  ]) {
    try {
      final f = File('/system/fonts/$name.ttf');
      if (await f.exists()) {
        fonts.add(pw.Font.ttf(ByteData.sublistView(await f.readAsBytes())));
      }
    } catch (_) {
      // Skip unsupported or unreadable system font files on this device.
    }
  }
  final font = fonts.isEmpty ? pw.Font.courier() : fonts.first;
  pw.Widget label(String value, {double size = 12}) => pw.Text(
        value,
        style: pw.TextStyle(
          font: font,
          fontSize: size,
          fontFallback: fonts.skip(1).toList(),
        ),
      );

  if (key) {
    pdf.addPage(pw.MultiPage(
      maxPages: 20 + questions.length * 2,
      build: (_) => [
        label('ANSWER KEY   $title', size: 16),
        for (final (i, q) in questions.indexed) ...[
          pw.SizedBox(height: 18),
          label('${i + 1}. ${q["prompt"]}  [${q["marks"]} marks]'),
          label('Answer: ${q["answer"]}'),
          for (final r in (q['rubric'] as List))
            label('${r["points"]}  ${r["label"]}'),
        ],
      ],
    ));
  } else {
    for (final copy in copies) {
      final idx = copy['page'] as int;
      final paperId = (copy['paper'] as int?) ?? 0;
      final qrData = encodePageQr(
        paperId: paperId,
        page: idx,
        studentCode: copy['student_code'] as String,
        fullName: copy['full_name'] as String,
        token: copy['token'] as String,
      );
      pdf.addPage(pw.Page(
        pageFormat: const PdfPageFormat(595, 842),
        margin: pw.EdgeInsets.zero,
        build: (_) {
          final items = <pw.Widget>[];
          void put(num x, num y, pw.Widget child) => items.add(pw.Positioned(
              left: x.toDouble(), top: y.toDouble(), child: child));

          // Four black corner registration squares centered at (24,24), (571,24), (571,818), (24,818).
          for (final x in [24, 571]) {
            for (final y in [24, 818]) {
              put(
                x - 8,
                y - 8,
                pw.Container(width: 16, height: 16, color: PdfColors.black),
              );
            }
          }

          // Header: exam title, student name & ID, page number, and student QR code.
          put(
            50,
            32,
            pw.SizedBox(
              width: 390,
              child: pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                alignment: pw.Alignment.centerLeft,
                child: label(title, size: 14),
              ),
            ),
          );
          put(
            50,
            58,
            pw.SizedBox(
              width: 390,
              child: pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                alignment: pw.Alignment.centerLeft,
                child: label('${copy["full_name"]}  |  ID: ${copy["student_code"]}'),
              ),
            ),
          );
          put(
            50,
            84,
            label(
              'Page ${idx + 1} of ${pages.length}   Fill one circle per MCQ. Double marks score 0.',
              size: 9.5,
            ),
          );
          put(
            456,
            26,
            pw.Container(
              width: 86,
              height: 86,
              padding: const pw.EdgeInsets.all(4),
              color: PdfColors.white,
              child: pw.BarcodeWidget(
                barcode: pw.Barcode.qrCode(),
                data: qrData,
                width: 78,
                height: 78,
                drawText: false,
              ),
            ),
          );

          for (final box in (pages[idx] as List)) {
            final q = questions[box['q'] as int];
            int top = box['top'] as int;
            for (final line in (box['lines'] as List)) {
              put(50, top, label(line as String));
              top += 16;
            }
            int y = box['y'] as int;
            final choiceCount = box['choices'] as int;
            if (choiceCount > 0) {
              for (int j = 0; j < choiceCount; j++) {
                put(
                  55,
                  y + 7,
                  pw.Container(
                    width: 16,
                    height: 16,
                    decoration: pw.BoxDecoration(
                      shape: pw.BoxShape.circle,
                      border: pw.Border.all(),
                    ),
                  ),
                );
                put(
                  83,
                  y + 8,
                  pw.SizedBox(
                    width: 455,
                    child: pw.FittedBox(
                      fit: pw.BoxFit.scaleDown,
                      alignment: pw.Alignment.centerLeft,
                      child: label('${"ABCD"[j]}. ${q["options"][j]}'),
                    ),
                  ),
                );
                y += 30;
              }
            } else {
              put(
                50,
                y,
                pw.Container(
                  width: 495,
                  height: (box['height'] as int).toDouble(),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.grey500),
                  ),
                ),
              );
            }
          }
          return pw.Stack(
            children: [pw.SizedBox(width: 595, height: 842), ...items],
          );
        },
      ));
    }
  }
  return pdf.save();
}

/// Renders one individual personalized multi-page PDF for a single student.
Future<({String filename, Uint8List bytes})> renderStudentPaper(
  String title,
  List questions,
  List pages,
  List<RowData> studentCopies,
) async {
  if (studentCopies.isEmpty) {
    throw StateError('No pages found for student');
  }
  final first = studentCopies.first;
  final name = studentPdfFilename(
    title,
    first['student_code'] as String,
    first['full_name'] as String,
  );
  final bytes = await renderPaper(title, questions, pages, studentCopies);
  return (filename: name, bytes: bytes);
}

class BatchPdfExport {
  final Directory directory;
  final List<File> pdfFiles;
  final File zipFile;

  const BatchPdfExport({
    required this.directory,
    required this.pdfFiles,
    required this.zipFile,
  });
}

/// Generates one individual PDF per student on disk AND bundles them into a ZIP archive.
Future<BatchPdfExport> exportAllStudentPdfs({
  required int paperId,
  required String title,
  required List questions,
  required List pages,
  required List<RowData> allCopies,
  required Directory rootDir,
}) async {
  final slug = sanitizeSlug(title, maxLength: 32);
  final outDir = Directory(p.join(rootDir.path, 'exports', '${paperId}_$slug'));
  await outDir.create(recursive: true);

  final byStudent = <int, List<RowData>>{};
  for (final c in allCopies) {
    byStudent.putIfAbsent(c['student'] as int, () => []).add(c);
  }

  final files = <File>[];
  final archiveEntries = <String, Uint8List>{};
  for (final entry in byStudent.entries) {
    final sorted = [...entry.value]
      ..sort((a, b) => (a['page'] as int).compareTo(b['page'] as int));
    final rendered = await renderStudentPaper(title, questions, pages, sorted);
    final file = File(p.join(outDir.path, rendered.filename));
    await file.writeAsBytes(rendered.bytes, flush: true);
    files.add(file);
    archiveEntries[rendered.filename] = rendered.bytes;
  }

  final zipBytes = buildStoreZip(archiveEntries);
  final zipFile = File(p.join(outDir.path, '${slug}_all_students.zip'));
  await zipFile.writeAsBytes(zipBytes, flush: true);

  return BatchPdfExport(directory: outDir, pdfFiles: files, zipFile: zipFile);
}

final List<int> _crc32Table = () {
  final table = List<int>.filled(256, 0);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[i] = c;
  }
  return table;
}();

int _crc32(Uint8List data) {
  var crc = 0xFFFFFFFF;
  for (final b in data) {
    crc = _crc32Table[(crc ^ b) & 0xFF] ^ (crc >>> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// Pure-Dart PKZIP (store method 0) archive builder with zero external dependencies.
Uint8List buildStoreZip(Map<String, Uint8List> files) {
  final out = BytesBuilder(copy: false);
  final central = BytesBuilder(copy: false);
  var offset = 0;
  var count = 0;

  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final data = entry.value;
    final crc = _crc32(data);

    final local = ByteData(30);
    local.setUint32(0, 0x04034b50, Endian.little);
    local.setUint16(4, 20, Endian.little); // version needed
    local.setUint16(6, 0x0800, Endian.little); // UTF-8 filename flag
    local.setUint16(8, 0, Endian.little); // method 0 = store
    local.setUint16(10, 0, Endian.little); // mod time
    local.setUint16(12, 0x21, Endian.little); // mod date
    local.setUint32(14, crc, Endian.little);
    local.setUint32(18, data.length, Endian.little);
    local.setUint32(22, data.length, Endian.little);
    local.setUint16(26, nameBytes.length, Endian.little);
    local.setUint16(28, 0, Endian.little); // extra length

    out.add(local.buffer.asUint8List());
    out.add(nameBytes);
    out.add(data);

    final cd = ByteData(46);
    cd.setUint32(0, 0x02014b50, Endian.little);
    cd.setUint16(4, 20, Endian.little); // version made by
    cd.setUint16(6, 20, Endian.little); // version needed
    cd.setUint16(8, 0x0800, Endian.little); // UTF-8
    cd.setUint16(10, 0, Endian.little); // store
    cd.setUint16(12, 0, Endian.little);
    cd.setUint16(14, 0x21, Endian.little);
    cd.setUint32(16, crc, Endian.little);
    cd.setUint32(20, data.length, Endian.little);
    cd.setUint32(24, data.length, Endian.little);
    cd.setUint16(28, nameBytes.length, Endian.little);
    cd.setUint16(30, 0, Endian.little);
    cd.setUint16(32, 0, Endian.little);
    cd.setUint16(34, 0, Endian.little);
    cd.setUint16(36, 0, Endian.little);
    cd.setUint32(38, 0, Endian.little);
    cd.setUint32(42, offset, Endian.little);

    central.add(cd.buffer.asUint8List());
    central.add(nameBytes);

    offset += 30 + nameBytes.length + data.length;
    count++;
  }

  final cdBytes = central.toBytes();
  out.add(cdBytes);

  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(4, 0, Endian.little);
  eocd.setUint16(6, 0, Endian.little);
  eocd.setUint16(8, count, Endian.little);
  eocd.setUint16(10, count, Endian.little);
  eocd.setUint32(12, cdBytes.length, Endian.little);
  eocd.setUint32(16, offset, Endian.little);
  eocd.setUint16(20, 0, Endian.little);
  out.add(eocd.buffer.asUint8List());

  return out.toBytes();
}
