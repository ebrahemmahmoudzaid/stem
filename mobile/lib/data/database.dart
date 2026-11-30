import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// On-device SQLite database (offline-first). All SmartGrade data lives here.
class LocalDatabase {
  static const fileName = 'smartgrade.db';
  static const version = 1;

  /// [factory] lets tests use sqflite_common_ffi; the app uses the default.
  static Future<Database> open({DatabaseFactory? factory, String? path}) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), fileName);
    return f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: version,
        onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, v) async {
          final b = db.batch();
          for (final sql in schemaV1) {
            b.execute(sql);
          }
          await b.commit(noResult: true);
        },
      ),
    );
  }

  static const schemaV1 = <String>[
    '''CREATE TABLE students(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      student_code TEXT NOT NULL UNIQUE,
      full_name TEXT NOT NULL,
      created_at TEXT NOT NULL)''',
    '''CREATE TABLE exams(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      subject TEXT NOT NULL DEFAULT '',
      description TEXT NOT NULL DEFAULT '',
      total_questions INTEGER NOT NULL CHECK(total_questions BETWEEN 1 AND 100),
      choices_count INTEGER NOT NULL DEFAULT 4 CHECK(choices_count BETWEEN 2 AND 4),
      created_at TEXT NOT NULL)''',
    '''CREATE TABLE answer_keys(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      exam_id INTEGER NOT NULL REFERENCES exams(id) ON DELETE CASCADE,
      question_number INTEGER NOT NULL,
      correct_answer TEXT NOT NULL,
      UNIQUE(exam_id, question_number))''',
    '''CREATE TABLE submissions(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      student_id INTEGER NOT NULL REFERENCES students(id) ON DELETE CASCADE,
      exam_id INTEGER NOT NULL REFERENCES exams(id) ON DELETE CASCADE,
      image_path TEXT NOT NULL DEFAULT '',
      preview_path TEXT,
      total_questions INTEGER NOT NULL,
      correct_count INTEGER NOT NULL,
      wrong_count INTEGER NOT NULL,
      unanswered_count INTEGER NOT NULL,
      review_count INTEGER NOT NULL,
      percentage REAL NOT NULL,
      warnings TEXT NOT NULL DEFAULT '',
      source TEXT NOT NULL DEFAULT 'manual',
      created_at TEXT NOT NULL)''',
    '''CREATE TABLE student_answers(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      submission_id INTEGER NOT NULL REFERENCES submissions(id) ON DELETE CASCADE,
      question_number INTEGER NOT NULL,
      selected_answer TEXT,
      correct_answer TEXT,
      status TEXT NOT NULL,
      confidence REAL NOT NULL DEFAULT 0,
      manually_reviewed INTEGER NOT NULL DEFAULT 0)''',
    'CREATE INDEX idx_answers_sub ON student_answers(submission_id)',
    'CREATE INDEX idx_sub_exam ON submissions(exam_id)',
    'CREATE INDEX idx_sub_student ON submissions(student_id)',
  ];
}
