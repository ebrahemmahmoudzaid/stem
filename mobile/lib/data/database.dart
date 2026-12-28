import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// On-device SQLite database (offline-first).
/// Stores students, English MCQ+Essay exams, per-student pages, scanned crops,
/// offline MCQ grades (with double/ambiguous review flag), and final AI essay grades.
class LocalDatabase {
  static const fileName = 'smartgrade.db';
  static const version = 3;

  static const schemaV3 = <String>[
    '''CREATE TABLE students(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      student_code TEXT NOT NULL UNIQUE,
      full_name TEXT NOT NULL,
      created_at TEXT NOT NULL)''',
    '''CREATE TABLE bank(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      subject TEXT NOT NULL,
      question TEXT NOT NULL)''',
    '''CREATE TABLE papers(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      subject TEXT NOT NULL,
      questions TEXT NOT NULL,
      layout TEXT NOT NULL,
      created_at TEXT NOT NULL DEFAULT '')''',
    '''CREATE TABLE copies(
      token TEXT PRIMARY KEY,
      paper INTEGER NOT NULL REFERENCES papers(id) ON DELETE CASCADE,
      student INTEGER NOT NULL REFERENCES students(id) ON DELETE CASCADE,
      page INTEGER NOT NULL,
      scanned INTEGER NOT NULL DEFAULT 0,
      page_image_path TEXT,
      UNIQUE(paper, student, page))''',
    '''CREATE TABLE responses(
      token TEXT NOT NULL REFERENCES copies(token) ON DELETE CASCADE,
      q INTEGER NOT NULL,
      crop BLOB,
      mark TEXT,
      PRIMARY KEY(token, q))''',
    '''CREATE TABLE grades(
      paper INTEGER NOT NULL REFERENCES papers(id) ON DELETE CASCADE,
      student INTEGER NOT NULL REFERENCES students(id) ON DELETE CASCADE,
      q INTEGER NOT NULL,
      result TEXT NOT NULL,
      PRIMARY KEY(paper, student, q))''',
    'CREATE INDEX idx_copies_paper_student ON copies(paper, student)',
    'CREATE INDEX idx_copies_student ON copies(student)',
    'CREATE INDEX idx_grades_student ON grades(student)',
    'CREATE INDEX idx_grades_paper ON grades(paper)',
  ];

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
          for (final sql in schemaV3) {
            b.execute(sql);
          }
          await b.commit(noResult: true);
        },
        onUpgrade: (db, old, target) async {
          if (old < 2) {
            for (final sql in schemaV3.skip(1)) {
              await db.execute(sql.replaceFirst('CREATE TABLE ', 'CREATE TABLE IF NOT EXISTS ').replaceFirst('CREATE INDEX ', 'CREATE INDEX IF NOT EXISTS '));
            }
          } else if (old < 3) {
            final cols = await db.rawQuery('PRAGMA table_info(papers)');
            if (!cols.any((c) => c['name'] == 'created_at')) {
              await db.execute("ALTER TABLE papers ADD COLUMN created_at TEXT NOT NULL DEFAULT ''");
            }
            await db.execute(
                'CREATE TABLE responses_tmp(token TEXT, q INTEGER, crop BLOB, mark TEXT)');
            await db.execute(
                'INSERT INTO responses_tmp(token, q, crop, mark) SELECT token, q, crop, mark FROM responses');
            await db.execute('DROP TABLE responses');

            await db.execute('''CREATE TABLE copies_new(
              token TEXT PRIMARY KEY,
              paper INTEGER NOT NULL REFERENCES papers(id) ON DELETE CASCADE,
              student INTEGER NOT NULL REFERENCES students(id) ON DELETE CASCADE,
              page INTEGER NOT NULL,
              scanned INTEGER NOT NULL DEFAULT 0,
              page_image_path TEXT,
              UNIQUE(paper, student, page))''');
            await db.execute('''INSERT INTO copies_new(token, paper, student, page, scanned)
              SELECT token, paper, student, page, COALESCE(scanned, 0)
              FROM copies
              WHERE paper IN (SELECT id FROM papers) AND student IN (SELECT id FROM students)''');
            await db.execute('DROP TABLE copies');
            await db.execute('ALTER TABLE copies_new RENAME TO copies');

            await db.execute('''CREATE TABLE responses(
              token TEXT NOT NULL REFERENCES copies(token) ON DELETE CASCADE,
              q INTEGER NOT NULL,
              crop BLOB,
              mark TEXT,
              PRIMARY KEY(token, q))''');
            await db.execute('''INSERT INTO responses(token, q, crop, mark)
              SELECT token, q, crop, mark FROM responses_tmp
              WHERE token IN (SELECT token FROM copies)''');
            await db.execute('DROP TABLE responses_tmp');

            await db.execute('''CREATE TABLE grades_new(
              paper INTEGER NOT NULL REFERENCES papers(id) ON DELETE CASCADE,
              student INTEGER NOT NULL REFERENCES students(id) ON DELETE CASCADE,
              q INTEGER NOT NULL,
              result TEXT NOT NULL,
              PRIMARY KEY(paper, student, q))''');
            await db.execute('''INSERT INTO grades_new(paper, student, q, result)
              SELECT paper, student, q, result FROM grades
              WHERE paper IN (SELECT id FROM papers) AND student IN (SELECT id FROM students)''');
            await db.execute('DROP TABLE grades');
            await db.execute('ALTER TABLE grades_new RENAME TO grades');

            await db.execute('DROP TABLE IF EXISTS corrections');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_copies_paper_student ON copies(paper, student)');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_copies_student ON copies(student)');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_grades_student ON grades(student)');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_grades_paper ON grades(paper)');
          }

          // Drop unused legacy v1 bubble-sheet tables if upgrading from v1/v2.
          await db.execute('DROP TABLE IF EXISTS student_answers');
          await db.execute('DROP TABLE IF EXISTS submissions');
          await db.execute('DROP TABLE IF EXISTS answer_keys');
          await db.execute('DROP TABLE IF EXISTS exams');
        },
      ),
    );
  }
}
