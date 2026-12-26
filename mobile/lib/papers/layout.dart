import 'dart:io';
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

typedef RowData = Map<String, dynamic>;
const kinds = [
  'Choice',
  'Short answer',
  'Numerical',
  'Essay',
  'Mathematical working'
];
const subjects = [
  'Mathematics',
  'Physics',
  'Chemistry',
  'Biology',
  'Computer science'
];

void validate(RowData q) {
  final options = q['options'] as List, rubric = q['rubric'] as List;
  final marks = q['marks'] as int;
  if (!kinds.contains(q['kind']) ||
      marks < 1 ||
      marks > 100 ||
      (q['prompt'] as String).trim().isEmpty ||
      q['prompt'].length > 480 ||
      (q['answer'] as String).trim().isEmpty ||
      q['answer'].length > 500) {
    throw const FormatException('Provide a question, answer and 1–100 marks.');
  }
  if (q['kind'] == 'Choice') {
    if (options.length < 2 ||
        options.length > 4 ||
        options.any((o) => o.trim().isEmpty || o.length > 60) ||
        !('ABCD'
            .substring(0, options.length)
            .split('')
            .contains(q['answer']))) {
      throw const FormatException(
          'Enter 2–4 options of up to 60 characters and one correct letter.');
    }
  } else if (rubric.length > 10 ||
      rubric.any((r) =>
          r['points'] <= 0 ||
          r['label'].trim().isEmpty ||
          r['label'].length > 120) ||
      rubric.fold<int>(0, (n, r) => n + (r['points'] as int)) != marks) {
    throw const FormatException(
        'Use up to 10 criteria with positive points adding up to the marks.');
  }
}

List<String> lines(String text, [int width = 68]) {
  final result = <String>[];
  for (var line in text.split('\n')) {
    while (line.length > width) {
      var n = line.lastIndexOf(' ', width);
      if (n < width ~/ 2) n = width;
      result.add(line.substring(0, n));
      line = line.substring(n).trimLeft();
    }
    result.add(line);
  }
  return result;
}

// A4 points measured from top left. The native reader uses 3 pixels per point.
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
      _ => 440
    };
    if (h + height > 650) {
      throw const FormatException(
          'Shorten the question or remove extra line breaks.');
    }
    if (y + h + height > 785) next();
    pages.last.add({
      'q': i,
      'top': y,
      'lines': prompt,
      'y': y + h,
      'height': height,
      'choices': options.length
    });
    y += h + height + 22;
    if (q['kind'] == 'Essay' || q['kind'] == 'Mathematical working') {
      for (int j = 0; j < (q['extra'] ?? 0); j++) {
        next();
        pages.last.add({
          'q': i,
          'top': 128,
          'lines': ['${i + 1}. Continued'],
          'y': 156,
          'height': 620,
          'choices': 0
        });
        y = 800;
      }
    }
  }
  return pages;
}

Future<Uint8List> renderPaper(
    String title, List questions, List pages, List copies,
    {bool key = false}) async {
  final pdf = pw.Document();
  final fonts = <pw.Font>[];
  for (final name in [
    'DroidSansMono',
    'Roboto-Regular',
    'NotoSansMath-Regular',
    'NotoSansSymbols-Regular'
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
  pw.Widget label(String value, {double size = 12}) => pw.Text(value,
      style: pw.TextStyle(
          font: font, fontSize: size, fontFallback: fonts.skip(1).toList()));
  if (key) {
    pdf.addPage(pw.MultiPage(
        maxPages: 20 + questions.length * 2,
        build: (_) => [
              label('TEACHER KEY   $title', size: 16),
              for (final (i, q) in questions.indexed) ...[
                pw.SizedBox(height: 18),
                label('${i + 1}. ${q["prompt"]}  [${q["marks"]}]'),
                label('Answer: ${q["answer"]}'),
                for (final r in q['rubric'])
                  label('${r["points"]}  ${r["label"]}')
              ]
            ]));
  } else {
    for (final copy in copies) {
      final idx = copy['page'] as int;
      pdf.addPage(pw.Page(
          pageFormat: const PdfPageFormat(595, 842),
          margin: pw.EdgeInsets.zero,
          build: (_) {
            final items = <pw.Widget>[];
            void put(num x, num y, pw.Widget child) => items.add(pw.Positioned(
                left: x.toDouble(), top: y.toDouble(), child: child));
            for (final x in [24, 571]) {
              for (final y in [24, 818]) {
                put(
                    x - 8,
                    y - 8,
                    pw.Container(
                        width: 16, height: 16, color: PdfColors.black));
              }
            }
            put(50, 38, label(title, size: 14));
            put(
                50,
                64,
                pw.SizedBox(
                    width: 390,
                    child: pw.FittedBox(
                        fit: pw.BoxFit.scaleDown,
                        alignment: pw.Alignment.centerLeft,
                        child: label(
                            '${copy["full_name"]}  /  ${copy["student_code"]}'))));
            put(
                50,
                88,
                label(
                    'Page ${idx + 1} of ${pages.length}    Fill one circle per choice question.',
                    size: 10));
            put(
                463,
                36,
                pw.BarcodeWidget(
                    barcode: pw.Barcode.qrCode(),
                    data: copy['token'],
                    width: 72,
                    height: 72,
                    drawText: false));
            for (final box in pages[idx]) {
              final q = questions[box['q']];
              int top = box['top'];
              for (final line in box['lines']) {
                put(50, top, label(line));
                top += 16;
              }
              int y = box['y'];
              if (box['choices'] > 0) {
                for (int j = 0; j < box['choices']; j++) {
                  put(
                      55,
                      y + 7,
                      pw.Container(
                          width: 16,
                          height: 16,
                          decoration: pw.BoxDecoration(
                              shape: pw.BoxShape.circle,
                              border: pw.Border.all())));
                  put(83, y + 8, label('${"ABCD"[j]}. ${q["options"][j]}'));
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
                            border: pw.Border.all(color: PdfColors.grey500))));
              }
            }
            return pw.Stack(
                children: [pw.SizedBox(width: 595, height: 842), ...items]);
          }));
    }
  }
  return pdf.save();
}
