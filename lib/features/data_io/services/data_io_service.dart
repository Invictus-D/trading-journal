import 'dart:isolate';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';
import 'package:drift/drift.dart';
import 'package:excel_plus/excel_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/trade_math.dart';
import '../../settings/update_checker.dart';
import '../../trades/domain/trade_models.dart';
import '../domain/csv_codec.dart';
import '../domain/export_backup_models.dart';

/// Phase 7 I/O service handling:
/// - CSV & Excel (`.xlsx`) reading and exporting
/// - PDF Performance Report generation (KPIs, equity curve, monthly summary, trade list)
/// - Full JSON / ZIP backup (all DB tables + screenshots) and safe schema-checked restore/merge
class DataIoService {
  DataIoService(this._db);

  final AppDatabase _db;

  static const maxEntryBytes = 25 * 1024 * 1024;
  static const maxTotalBytes = 100 * 1024 * 1024;
  static void checkInputSize(int bytes, {bool zip = false}) {
    final limit = zip ? maxTotalBytes + 2 * 1024 * 1024 : maxEntryBytes;
    if (bytes > limit) {
      throw FormatException(
        'File exceeds ${limit ~/ 1048576} MiB. Split it before importing.',
      );
    }
  }

  static int checkArchiveSize(int total, int size) {
    if (size > maxEntryBytes || total + size > maxTotalBytes) {
      throw const FormatException(
        'Backup limit is 25 MiB per file and 100 MiB total. Reduce screenshots or export JSON.',
      );
    }
    return total + size;
  }

  /// Reads tabular string rows from a `.csv` or `.xlsx` file.
  Future<List<List<String>>> readSpreadsheetRows({
    required Uint8List bytes,
    required String fileName,
  }) async {
    checkInputSize(bytes.length);
    return _decodeRowsInIsolate(bytes, fileName);
  }

  static Future<List<List<String>>> _decodeRowsInIsolate(
    Uint8List bytes,
    String fileName,
  ) => Isolate.run(() => _decodeRows(bytes, fileName));

  static List<List<String>> _decodeRows(Uint8List bytes, String fileName) {
    final ext = p.extension(fileName).toLowerCase();
    if (ext == '.xlsx' || ext == '.xls') {
      var expanded = 0;
      for (final entry in ZipDecoder().decodeBytes(bytes)) {
        expanded = checkArchiveSize(expanded, entry.size);
      }
      final workbook = Excel.decodeBytes(bytes);
      if (workbook.tables.isEmpty) return const [];
      final sheet = workbook.tables.values.first;
      final rows = <List<String>>[];
      for (final row in sheet.rows) {
        final cells = row.map((cell) => _cellToString(cell?.value)).toList();
        if (cells.any((c) => c.trim().isNotEmpty)) {
          if (rows.length >= 50001) {
            throw const FormatException('Import up to 50,000 rows at a time.');
          }
          rows.add(cells);
        }
      }
      return rows;
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    return CsvCodecSimple.parse(text);
  }

  static String _cellToString(CellValue? value) {
    if (value == null) return '';
    if (value is TextCellValue) return value.value.toString();
    if (value is IntCellValue) return value.value.toString();
    if (value is DoubleCellValue) return value.value.toString();
    if (value is BoolCellValue) return value.value.toString();
    if (value is DateCellValue) {
      return '${value.year.toString().padLeft(4, '0')}-'
          '${value.month.toString().padLeft(2, '0')}-'
          '${value.day.toString().padLeft(2, '0')}';
    }
    if (value is DateTimeCellValue) {
      return '${value.year.toString().padLeft(4, '0')}-'
          '${value.month.toString().padLeft(2, '0')}-'
          '${value.day.toString().padLeft(2, '0')} '
          '${value.hour.toString().padLeft(2, '0')}:'
          '${value.minute.toString().padLeft(2, '0')}:'
          '${value.second.toString().padLeft(2, '0')}';
    }
    return value.toString();
  }

  static Future<Uint8List> _encodeCsvBytes(
    List<TradeRecord> trades,
    Map<String, String> accountNames,
  ) => Isolate.run(
    () => utf8.encode(
      ExportEngine.tradesToCsv(trades, accountNames: accountNames),
    ),
  );

  /// Writes and shares a CSV file containing [trades].
  Future<void> exportAndShareCsv({
    required List<TradeRecord> trades,
    required Map<String, String> accountNames,
  }) async {
    final bytes = await _encodeCsvBytes(trades, accountNames);
    final dir = await getTemporaryDirectory();
    final stamp = _fileStamp(DateTime.now());
    final file = File(p.join(dir.path, 'trading_journal_$stamp.csv'));
    await file.writeAsBytes(bytes);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: 'Trading Journal CSV Export (${trades.length} trades)',
      ),
    );
  }

  static Future<Uint8List> buildWorkbook(
    List<TradeRecord> trades,
    Map<String, String> accountNames,
  ) => Isolate.run(() {
    final rows = ExportEngine.tradesToRows(trades, accountNames: accountNames);
    final excel = Excel.createExcel();
    final defaultSheet = excel.getDefaultSheet() ?? 'Sheet1';
    final sheet = excel[defaultSheet];
    for (final row in rows) {
      sheet.appendRow(
        row.map<CellValue?>((val) {
          if (val == null || val == '') return TextCellValue('');
          if (val is int) return IntCellValue(val);
          if (val is double) return DoubleCellValue(val);
          return TextCellValue(val.toString());
        }).toList(),
      );
    }
    final encoded = excel.encode();
    if (encoded == null) {
      throw StateError('Failed to encode Excel workbook.');
    }
    return Uint8List.fromList(encoded);
  });

  /// Builds, writes, and shares an Excel (`.xlsx`) workbook containing [trades].
  Future<void> exportAndShareXlsx({
    required List<TradeRecord> trades,
    required Map<String, String> accountNames,
  }) async {
    final encoded = await buildWorkbook(trades, accountNames);
    final dir = await getTemporaryDirectory();
    final stamp = _fileStamp(DateTime.now());
    final file = File(p.join(dir.path, 'trading_journal_$stamp.xlsx'));
    await file.writeAsBytes(encoded);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: 'Trading Journal Excel Export (${trades.length} trades)',
      ),
    );
  }

  /// Generates a PDF Performance Report (summary KPIs, equity curve, monthly
  /// breakdown, and full trade list) and opens the native share/print sheet.
  Future<void> exportAndSharePdf({
    required List<TradeRecord> trades,
    required String scopeLabel,
  }) async {
    final bytes = await buildPerformancePdfBytes(
      trades: trades,
      scopeLabel: scopeLabel,
    );
    final stamp = _fileStamp(DateTime.now());
    await Printing.sharePdf(
      bytes: bytes,
      filename: 'trading_journal_report_$stamp.pdf',
    );
  }

  /// Pure builder for PDF bytes (uses ASCII amounts so standard Helvetica never shows missing glyphs).
  Future<Uint8List> buildPerformancePdfBytes({
    required List<TradeRecord> trades,
    required String scopeLabel,
  }) async {
    final closed =
        trades
            .where((t) => t.status == TradeStatus.closed || t.totalExitQty > 0)
            .toList()
          ..sort(
            (a, b) => (a.exitAt ?? a.entryAt).compareTo(b.exitAt ?? b.entryAt),
          );

    final metrics = TradeMath.summarize(
      closed
          .map(
            (t) => ClosedTradeSummary(
              grossPnl: t.grossPnl,
              charges: t.totalCharges,
              rMultiple: t.rMultiple,
            ),
          )
          .toList(),
    );

    final equity = <double>[0];
    var run = 0.0;
    final monthlyPnl = <String, double>{};
    final monthlyCounts = <String, int>{};
    for (final t in closed) {
      run += t.netPnl;
      equity.add(run);
      final seenMonths = <String>{};
      for (final slice in t.byExitDay) {
        final dt = (slice.exitAt ?? slice.entryAt).toLocal();
        final ym = '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
        monthlyPnl[ym] = (monthlyPnl[ym] ?? 0) + slice.netPnl;
        if (seenMonths.add(ym)) {
          monthlyCounts[ym] = (monthlyCounts[ym] ?? 0) + 1;
        }
      }
    }

    String fmtAmount(double v, {bool sign = false}) {
      final absStr = v.abs().toStringAsFixed(2);
      final prefix = v == 0
          ? ''
          : v < 0
          ? '-'
          : (sign ? '+' : '');
      return '$prefix$absStr';
    }

    final doc = pw.Document();
    final sortedMonths = monthlyPnl.keys.toList()..sort();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          // Header.
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'Trading Journal Performance Report',
                    style: const pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.blueGrey900,
                    ),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Text(
                    scopeLabel,
                    style: const pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
              pw.Text(
                'Generated ${_isoDate(DateTime.now())}',
                style: const pw.TextStyle(
                  fontSize: 9,
                  color: PdfColors.grey600,
                ),
              ),
            ],
          ),
          pw.Divider(color: PdfColors.blueGrey200, height: 18),

          // Summary KPI Grid.
          pw.Text(
            'SUMMARY KPIs',
            style: const pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.blueGrey700,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _pdfKpi(
                'Net P&L',
                fmtAmount(metrics.netPnl, sign: true),
                metrics.netPnl >= 0 ? PdfColors.green800 : PdfColors.red800,
              ),
              _pdfKpi(
                'Gross P&L',
                fmtAmount(metrics.grossPnl, sign: true),
                PdfColors.blueGrey900,
              ),
              _pdfKpi(
                'Total Charges',
                fmtAmount(-metrics.totalCharges),
                PdfColors.blueGrey800,
              ),
              _pdfKpi(
                'Win Rate',
                '${metrics.winRatePct.toStringAsFixed(1)}% (${metrics.winCount}W/${metrics.lossCount}L)',
                PdfColors.blueGrey900,
              ),
              _pdfKpi(
                'Profit Factor',
                metrics.profitFactor.isFinite
                    ? metrics.profitFactor.toStringAsFixed(2)
                    : 'INF',
                PdfColors.blueGrey900,
              ),
              _pdfKpi(
                'Expectancy',
                fmtAmount(metrics.expectancy, sign: true),
                metrics.expectancy >= 0 ? PdfColors.green800 : PdfColors.red800,
              ),
              _pdfKpi(
                'Avg R',
                metrics.avgRMultiple == null
                    ? '-'
                    : '${metrics.avgRMultiple! >= 0 ? '+' : ''}${metrics.avgRMultiple!.toStringAsFixed(2)}R',
                PdfColors.blueGrey900,
              ),
              _pdfKpi(
                'Max Drawdown',
                metrics.maxDrawdown > 0 ? fmtAmount(-metrics.maxDrawdown) : '0',
                metrics.maxDrawdown > 0
                    ? PdfColors.red800
                    : PdfColors.blueGrey800,
              ),
            ],
          ),
          pw.SizedBox(height: 16),

          // Equity Curve Graphic.
          if (equity.length >= 2) ...[
            pw.Text(
              'EQUITY CURVE (CUMULATIVE NET P&L)',
              style: const pw.TextStyle(
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.blueGrey700,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Container(
              height: 110,
              width: double.infinity,
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.blueGrey200),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.CustomPaint(
                size: const PdfPoint(480, 90),
                painter: (canvas, size) {
                  final minY = equity.reduce(math.min);
                  final maxY = equity.reduce(math.max);
                  final span = (maxY - minY) <= 0 ? 1.0 : (maxY - minY);
                  double mapX(int idx) => (idx / (equity.length - 1)) * size.x;
                  double mapY(double val) => ((val - minY) / span) * size.y;

                  // Zero baseline.
                  if (minY <= 0 && maxY >= 0) {
                    canvas
                      ..setStrokeColor(PdfColors.grey400)
                      ..setLineWidth(0.5)
                      ..drawLine(0, mapY(0), size.x, mapY(0))
                      ..strokePath();
                  }

                  canvas
                    ..setStrokeColor(
                      metrics.netPnl >= 0
                          ? PdfColors.green700
                          : PdfColors.red700,
                    )
                    ..setLineWidth(1.8)
                    ..moveTo(mapX(0), mapY(equity[0]));
                  for (var i = 1; i < equity.length; i++) {
                    canvas.lineTo(mapX(i), mapY(equity[i]));
                  }
                  canvas.strokePath();
                },
              ),
            ),
            pw.SizedBox(height: 16),
          ],

          // Monthly Calendar Summary.
          if (sortedMonths.isNotEmpty) ...[
            pw.Text(
              'MONTHLY SUMMARY',
              style: const pw.TextStyle(
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.blueGrey700,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headerStyle: const pw.TextStyle(
                fontSize: 8.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(
                color: PdfColors.blueGrey800,
              ),
              cellStyle: const pw.TextStyle(fontSize: 8.5),
              headers: ['Month', 'Closed Trades', 'Net P&L'],
              data: [
                for (final m in sortedMonths)
                  [
                    m,
                    monthlyCounts[m].toString(),
                    fmtAmount(monthlyPnl[m] ?? 0, sign: true),
                  ],
              ],
            ),
            pw.SizedBox(height: 16),
          ],

          // Detailed Trade List (for review & tax filing).
          pw.Text(
            'TRADE LOG (${trades.length})',
            style: const pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.blueGrey700,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerStyle: const pw.TextStyle(
              fontSize: 7.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColors.blueGrey800,
            ),
            cellStyle: const pw.TextStyle(fontSize: 7.2),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 3,
            ),
            headers: [
              'Date',
              'Symbol',
              'Dir',
              'Qty',
              'Entry',
              'Exit',
              'Charges',
              'Net P&L',
              'R',
            ],
            data: [
              for (final t in trades)
                [
                  _isoDate(t.entryAt.toLocal()),
                  t.symbol,
                  t.direction == TradeDirection.long ? 'L' : 'S',
                  t.totalEntryQty.toStringAsFixed(
                    t.totalEntryQty % 1 == 0 ? 0 : 2,
                  ),
                  t.avgEntryPrice.toStringAsFixed(2),
                  t.avgExitPrice == null
                      ? 'Open'
                      : t.avgExitPrice!.toStringAsFixed(2),
                  t.totalCharges.toStringAsFixed(0),
                  fmtAmount(t.netPnl, sign: true),
                  t.rMultiple == null
                      ? '-'
                      : '${t.rMultiple! >= 0 ? '+' : ''}${t.rMultiple!.toStringAsFixed(1)}R',
                ],
            ],
          ),
        ],
      ),
    );
    return doc.save();
  }

  pw.Widget _pdfKpi(String label, String value, PdfColor valueColor) {
    return pw.Container(
      width: 126,
      padding: const pw.EdgeInsets.all(7),
      decoration: pw.BoxDecoration(
        color: PdfColors.grey100,
        borderRadius: pw.BorderRadius.circular(5),
        border: pw.Border.all(color: PdfColors.grey300),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            label,
            style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 9.5,
              fontWeight: pw.FontWeight.bold,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  /// Creates and shares a full backup (`.zip` with `backup.json` + screenshots, or plain `.json`).
  Future<void> exportAndShareBackup({required bool includeScreenshots}) async {
    final payload = await snapshot();
    final jsonStr = ExportEngine.encodeBackup(payload);
    final dir = await getTemporaryDirectory();
    final stamp = _fileStamp(DateTime.now());

    final jsonBytes = utf8.encode(jsonStr);
    checkArchiveSize(0, jsonBytes.length);
    if (!includeScreenshots) {
      final file = File(p.join(dir.path, 'trading_journal_backup_$stamp.json'));
      await file.writeAsBytes(jsonBytes);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'Trading Journal JSON Backup',
        ),
      );
      return;
    }

    var total = jsonBytes.length;
    final images = <File>[];
    final docs = await getApplicationDocumentsDirectory();
    final screenshotsRoot = p.normalize(p.join(docs.path, 'screenshots'));
    final addedNames = <String>{};
    Future<void> addImageIfExists(String filePath) async {
      final normalized = p.normalize(filePath);
      if (!p.isWithin(screenshotsRoot, normalized)) return;
      final f = File(normalized);
      if (!f.existsSync()) return;
      final base = p.basename(normalized);
      if (!addedNames.add(base)) return;
      total = checkArchiveSize(total, await f.length());
      images.add(f);
    }

    final attachRows = await (_db.select(
      _db.attachments,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final a in attachRows) {
      await addImageIfExists(a.filePath);
    }
    final pbExRows = await (_db.select(
      _db.playbookExamples,
    )..where((t) => t.deletedAt.isNull())).get();
    for (final e in pbExRows) {
      await addImageIfExists(e.filePath);
    }

    final file = File(p.join(dir.path, 'trading_journal_backup_$stamp.zip'));
    await _writeZipArchive(
      outputPath: file.path,
      jsonBytes: jsonBytes,
      imagePaths: [for (final image in images) image.path],
    );
    checkInputSize(await file.length(), zip: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: 'Trading Journal Full ZIP Backup (${addedNames.length} images)',
      ),
    );
  }

  static Future<void> _writeZipArchive({
    required String outputPath,
    required Uint8List jsonBytes,
    required List<String> imagePaths,
  }) => Isolate.run(() async {
    final zip = ZipFileEncoder()..create(outputPath);
    try {
      zip.addArchiveFile(
        ArchiveFile('backup.json', jsonBytes.length, jsonBytes),
      );
      for (final imagePath in imagePaths) {
        await zip.addFile(
          File(imagePath),
          'screenshots/${p.basename(imagePath)}',
        );
      }
      await zip.close();
    } catch (_) {
      try {
        await zip.close();
      } catch (_) {}
      final partial = File(outputPath);
      if (partial.existsSync()) {
        try {
          partial.deleteSync();
        } catch (_) {}
      }
      rethrow;
    }
  });

  static Future<({List<int>? backupBytes, Map<String, List<int>> images})>
  _extractZipBackup(Uint8List bytes) => Isolate.run(() {
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    List<int>? backupBytes;
    final images = <String, List<int>>{};
    var totalUnpacked = 0;
    for (final file in archive) {
      if (!file.isFile) continue;
      totalUnpacked = checkArchiveSize(totalUnpacked, file.size);
      final normalized = file.name.replaceAll('\\', '/');
      if (normalized == 'backup.json' ||
          normalized.endsWith('/backup.json')) {
        backupBytes = file.content as List<int>;
        continue;
      }
      if (normalized.startsWith('screenshots/')) {
        final safeBase = p.basename(normalized);
        if (safeBase.isEmpty || safeBase == '.' || safeBase == '..') continue;
        images[safeBase] = file.content as List<int>;
      }
    }
    return (backupBytes: backupBytes, images: images);
  });

  /// Safely restores & merges a `.zip` or `.json` backup with schema version check.
  Future<RestoreSummary> restoreFromBackupBytes({
    required Uint8List bytes,
    required String fileName,
    bool syncMerge = false,
    Map<String, String> downloadedImages = const {},
  }) async {
    if (!syncMerge) {
      checkInputSize(
        bytes.length,
        zip: p.extension(fileName).toLowerCase() == '.zip',
      );
    }
    String rawJson;
    final restoredFiles = <String, String>{if (syncMerge) ...downloadedImages};
    final pendingImages = <String, List<int>>{};

    final ext = p.extension(fileName).toLowerCase();
    if (ext == '.zip') {
      final extracted = await _extractZipBackup(bytes);
      final backupBytes = extracted.backupBytes;
      if (backupBytes == null) {
        throw const FormatException('ZIP archive is missing backup.json.');
      }
      pendingImages.addAll(extracted.images);
      rawJson = utf8.decode(backupBytes, allowMalformed: true);
    } else {
      rawJson = utf8.decode(bytes, allowMalformed: true);
    }

    final envelope = ExportEngine.decodeAndValidateBackup(rawJson);
    Directory? staged;
    try {
      if (pendingImages.isNotEmpty) {
        final docs = await getApplicationDocumentsDirectory();
        final folder = await Directory(
          p.join(docs.path, 'screenshots'),
        ).create(recursive: true);
        staged = await folder.createTemp('restore_');
        for (final item in pendingImages.entries) {
          final dest = p.join(staged.path, item.key);
          await File(dest).writeAsBytes(item.value);
          restoredFiles[item.key] = dest;
        }
      }
      final d = envelope.data;

      var accountsAdded = 0;
      var tradesAdded = 0;
      var tradesSkipped = 0;
      var tagsAdded = 0;
      var mistakesAdded = 0;
      var playbooksAdded = 0;
      var reviewsAdded = 0;

      List<Map<String, dynamic>> listOf(String key) {
        final raw = d[key];
        if (raw is! List) return const [];
        return raw.whereType<Map<String, dynamic>>().toList();
      }

      DateTime? parseOptDt(Object? v) =>
          v == null ? null : DateTime.tryParse(v.toString())?.toUtc();
      DateTime parseDt(Object? v) => parseOptDt(v) ?? DateTime.now().toUtc();
      double parseD(Object? v, [double fallback = 0]) => v is num
          ? v.toDouble()
          : (double.tryParse(v?.toString() ?? '') ?? fallback);
      double? parseOptD(Object? v) => v == null
          ? null
          : (v is num ? v.toDouble() : double.tryParse(v.toString()));
      int? parseOptI(Object? v) => v == null
          ? null
          : (v is num ? v.toInt() : int.tryParse(v.toString()));

      await _db.transaction(() async {
        // Accounts.
        final existingAccIds = (await _db.select(_db.accounts).get())
            .map((e) => e.id)
            .toSet();
        for (final row in listOf('accounts')) {
          final id = row['id']?.toString();
          final name = row['name']?.toString();
          if (id == null || name == null) continue;
          if (!syncMerge && existingAccIds.contains(id)) continue;
          if (existingAccIds.add(id)) accountsAdded++;
          await _db
              .into(_db.accounts)
              .insertOnConflictUpdate(
                AccountsCompanion.insert(
                  id: id,
                  name: name,
                  broker: Value(row['broker']?.toString()),
                  marketType: Value(row['marketType']?.toString() ?? 'mixed'),
                  currency: Value(row['currency']?.toString() ?? 'INR'),
                  startingBalance: Value(parseD(row['startingBalance'])),
                  dailyLossLimit: Value(parseOptD(row['dailyLossLimit'])),
                  dailyLossLimitPct: Value(parseOptD(row['dailyLossLimitPct'])),
                  maxTradesPerDay: Value(parseOptI(row['maxTradesPerDay'])),
                  defaultRiskPct: Value(parseD(row['defaultRiskPct'], 1.0)),
                  isArchived: Value(row['isArchived'] == true),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }

        // Account Transactions.
        final existingTxIds = (await _db.select(_db.accountTransactions).get())
            .map((e) => e.id)
            .toSet();
        for (final row in listOf('accountTransactions')) {
          final id = row['id']?.toString();
          final accId = row['accountId']?.toString();
          if (id == null || accId == null) continue;
          if (!syncMerge && existingTxIds.contains(id)) continue;
          existingTxIds.add(id);
          await _db
              .into(_db.accountTransactions)
              .insertOnConflictUpdate(
                AccountTransactionsCompanion.insert(
                  id: id,
                  accountId: accId,
                  type: row['type']?.toString() ?? 'deposit',
                  amount: parseD(row['amount']),
                  note: Value(row['note']?.toString()),
                  occurredAt: parseDt(row['occurredAt']),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }

        // Tags (remap ID if same name already exists locally).
        final tagIdMap = <String, String>{};
        final localTags = await _db.select(_db.tags).get();
        final localTagById = {for (final t in localTags) t.id: t};
        final localTagByName = {
          for (final t in localTags) t.name.toLowerCase(): t.id,
        };
        for (final row in listOf('tags')) {
          final id = row['id']?.toString();
          final name = row['name']?.toString();
          if (id == null || name == null) continue;
          final existingByName = localTagByName[name.toLowerCase()];
          if (existingByName != null && existingByName != id) {
            tagIdMap[id] = existingByName;
            final localTag = localTagById[existingByName];
            if (localTag != null &&
                localTag.deletedAt != null &&
                row['deletedAt'] == null) {
              await (_db.update(
                _db.tags,
              )..where((t) => t.id.equals(existingByName))).write(
                TagsCompanion(
                  deletedAt: const Value(null),
                  updatedAt: Value(DateTime.now().toUtc()),
                ),
              );
            }
            continue;
          }
          tagIdMap[id] = id;
          if (!syncMerge && localTagById.containsKey(id)) continue;
          if (!localTagById.containsKey(id)) tagsAdded++;
          await _db
              .into(_db.tags)
              .insertOnConflictUpdate(
                TagsCompanion.insert(
                  id: id,
                  name: name,
                  colorHex: Value(row['colorHex']?.toString()),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }

        // Mistakes (remap ID if same name already exists locally).
        final mistakeIdMap = <String, String>{};
        final localMistakes = await _db.select(_db.mistakes).get();
        final localMistakeById = {for (final m in localMistakes) m.id: m};
        final localMistakeByName = {
          for (final m in localMistakes) m.name.toLowerCase(): m.id,
        };
        for (final row in listOf('mistakes')) {
          final id = row['id']?.toString();
          final name = row['name']?.toString();
          if (id == null || name == null) continue;
          final existingByName = localMistakeByName[name.toLowerCase()];
          if (existingByName != null && existingByName != id) {
            mistakeIdMap[id] = existingByName;
            final localMistake = localMistakeById[existingByName];
            if (localMistake != null &&
                localMistake.deletedAt != null &&
                row['deletedAt'] == null) {
              await (_db.update(
                _db.mistakes,
              )..where((m) => m.id.equals(existingByName))).write(
                MistakesCompanion(
                  deletedAt: const Value(null),
                  updatedAt: Value(DateTime.now().toUtc()),
                ),
              );
            }
            continue;
          }
          mistakeIdMap[id] = id;
          if (!syncMerge && localMistakeById.containsKey(id)) continue;
          if (!localMistakeById.containsKey(id)) mistakesAdded++;
          await _db
              .into(_db.mistakes)
              .insertOnConflictUpdate(
                MistakesCompanion.insert(
                  id: id,
                  name: name,
                  description: Value(row['description']?.toString()),
                  colorHex: Value(row['colorHex']?.toString()),
                  isDefault: Value(row['isDefault'] == true),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }

        // Playbooks & examples.
        final existingPbIds = (await _db.select(_db.playbooks).get())
            .map((e) => e.id)
            .toSet();
        for (final row in listOf('playbooks')) {
          final id = row['id']?.toString();
          final name = row['name']?.toString();
          if (id == null || name == null) continue;
          if (!syncMerge && existingPbIds.contains(id)) continue;
          if (existingPbIds.add(id)) playbooksAdded++;
          await _db
              .into(_db.playbooks)
              .insertOnConflictUpdate(
                PlaybooksCompanion.insert(
                  id: id,
                  name: name,
                  description: Value(row['description']?.toString()),
                  entryRules: Value(row['entryRules']?.toString()),
                  exitRules: Value(row['exitRules']?.toString()),
                  idealConditions: Value(row['idealConditions']?.toString()),
                  colorHex: Value(row['colorHex']?.toString()),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }
        final existingExIds = (await _db.select(_db.playbookExamples).get())
            .map((e) => e.id)
            .toSet();
        for (final row in listOf('playbookExamples')) {
          final id = row['id']?.toString();
          final pbId = row['playbookId']?.toString();
          final rawPath = row['filePath']?.toString() ?? '';
          if (id == null || pbId == null) continue;
          if (!syncMerge && existingExIds.contains(id)) continue;
          existingExIds.add(id);
          final restored = restoredFiles[p.basename(rawPath)];
          final mappedPath = restored ?? '';
          await _db
              .into(_db.playbookExamples)
              .insertOnConflictUpdate(
                PlaybookExamplesCompanion.insert(
                  id: id,
                  playbookId: pbId,
                  filePath: mappedPath,
                  caption: Value(row['caption']?.toString()),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }

        // Checklist templates & items.
        if (syncMerge) {
          for (final row in listOf('checklistTemplates')) {
            await (_db.delete(
              _db.checklistTemplateItems,
            )..where((i) => i.templateId.equals(row['id'].toString()))).go();
          }
        }
        final existingTplIds = (await _db.select(_db.checklistTemplates).get())
            .map((e) => e.id)
            .toSet();
        for (final row in listOf('checklistTemplates')) {
          final id = row['id']?.toString();
          final name = row['name']?.toString();
          if (id == null || name == null) continue;
          if (!syncMerge && existingTplIds.contains(id)) continue;
          existingTplIds.add(id);
          await _db
              .into(_db.checklistTemplates)
              .insertOnConflictUpdate(
                ChecklistTemplatesCompanion.insert(
                  id: id,
                  name: name,
                  playbookId: Value(row['playbookId']?.toString()),
                  isDefault: Value(row['isDefault'] == true),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }
        for (final row in listOf('checklistTemplateItems')) {
          final id = row['id']?.toString();
          final tplId = row['templateId']?.toString();
          final label = row['label']?.toString();
          if (id == null || tplId == null || label == null) continue;
          await _db
              .into(_db.checklistTemplateItems)
              .insertOnConflictUpdate(
                ChecklistTemplateItemsCompanion.insert(
                  id: id,
                  templateId: tplId,
                  label: label,
                  sortOrder: Value(parseOptI(row['sortOrder']) ?? 0),
                  isRequired: Value(row['isRequired'] == true),
                ),
              );
        }

        // Trades (safe merge: skip existing trade IDs).
        final existingTradeIds = (await _db.select(_db.trades).get())
            .map((e) => e.id)
            .toSet();
        final skippedTradeIds = <String>{};
        for (final row in listOf('trades')) {
          final id = row['id']?.toString();
          final accId = row['accountId']?.toString();
          final sym = row['symbol']?.toString();
          if (id == null || accId == null || sym == null) continue;
          if (syncMerge && existingTradeIds.contains(id)) {
            final current = await (_db.select(
              _db.trades,
            )..where((t) => t.id.equals(id))).getSingle();
            if (!parseDt(row['updatedAt']).isAfter(current.updatedAt)) {
              skippedTradeIds.add(id);
              tradesSkipped++;
              continue;
            }
            await (_db.delete(
              _db.tradeExecutions,
            )..where((r) => r.tradeId.equals(id))).go();
            await (_db.delete(
              _db.attachments,
            )..where((r) => r.tradeId.equals(id))).go();
            await (_db.delete(
              _db.tradeTags,
            )..where((r) => r.tradeId.equals(id))).go();
            await (_db.delete(
              _db.tradeMistakes,
            )..where((r) => r.tradeId.equals(id))).go();
            await (_db.delete(
              _db.tradeChecklistItems,
            )..where((r) => r.tradeId.equals(id))).go();
          } else if (existingTradeIds.contains(id)) {
            tradesSkipped++;
            skippedTradeIds.add(id);
            continue;
          }
          existingTradeIds.add(id);
          tradesAdded++;
          await _db
              .into(_db.trades)
              .insertOnConflictUpdate(
                TradesCompanion.insert(
                  id: id,
                  accountId: accId,
                  playbookId: Value(row['playbookId']?.toString()),
                  symbol: sym,
                  market: row['market']?.toString() ?? 'equity',
                  sector: Value(row['sector']?.toString()),
                  direction: row['direction']?.toString() ?? 'long',
                  status: Value(row['status']?.toString() ?? 'closed'),
                  entryPrice: parseD(row['entryPrice']),
                  exitPrice: Value(parseOptD(row['exitPrice'])),
                  quantity: parseD(row['quantity']),
                  lotSize: Value(parseOptD(row['lotSize'])),
                  quoteRate: Value(parseD(row['quoteRate'], 1)),
                  stopLoss: Value(parseOptD(row['stopLoss'])),
                  takeProfit: Value(parseOptD(row['takeProfit'])),
                  entryAt: parseDt(row['entryAt']),
                  exitAt: Value(parseOptDt(row['exitAt'])),
                  brokerage: Value(parseD(row['brokerage'])),
                  stt: Value(parseD(row['stt'])),
                  gst: Value(parseD(row['gst'])),
                  otherCharges: Value(parseD(row['otherCharges'])),
                  slippage: Value(parseD(row['slippage'])),
                  grossPnl: Value(parseD(row['grossPnl'])),
                  netPnl: Value(parseD(row['netPnl'])),
                  rMultiple: Value(parseOptD(row['rMultiple'])),
                  preMood: Value(row['preMood']?.toString()),
                  postMood: Value(row['postMood']?.toString()),
                  disciplineScore: Value(parseOptI(row['disciplineScore'])),
                  rationale: Value(row['rationale']?.toString()),
                  notes: Value(row['notes']?.toString()),
                  externalRef: Value(row['externalRef']?.toString()),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }

        for (final row in listOf('tradeExecutions')) {
          final id = row['id']?.toString();
          final tradeId = row['tradeId']?.toString();
          if (id == null ||
              tradeId == null ||
              skippedTradeIds.contains(tradeId)) {
            continue;
          }
          await _db
              .into(_db.tradeExecutions)
              .insertOnConflictUpdate(
                TradeExecutionsCompanion.insert(
                  id: id,
                  tradeId: tradeId,
                  legType: row['legType']?.toString() ?? 'entry',
                  price: parseD(row['price']),
                  quantity: parseD(row['quantity']),
                  charges: Value(parseD(row['charges'])),
                  executedAt: parseDt(row['executedAt']),
                  note: Value(row['note']?.toString()),
                  externalFillId: Value(row['externalFillId']?.toString()),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }

        for (final row in listOf('attachments')) {
          final id = row['id']?.toString();
          final tradeId = row['tradeId']?.toString();
          final rawPath = row['filePath']?.toString() ?? '';
          if (id == null ||
              tradeId == null ||
              skippedTradeIds.contains(tradeId)) {
            continue;
          }
          final restored = restoredFiles[p.basename(rawPath)];
          final mappedPath = restored ?? '';
          await _db
              .into(_db.attachments)
              .insertOnConflictUpdate(
                AttachmentsCompanion.insert(
                  id: id,
                  tradeId: tradeId,
                  kind: Value(row['kind']?.toString() ?? 'entry_chart'),
                  filePath: mappedPath,
                  caption: Value(row['caption']?.toString()),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }

        for (final row in listOf('tradeTags')) {
          final tradeId = row['tradeId']?.toString();
          final origTagId = row['tagId']?.toString();
          if (tradeId == null ||
              origTagId == null ||
              skippedTradeIds.contains(tradeId)) {
            continue;
          }
          final mappedTag = tagIdMap[origTagId] ?? origTagId;
          await _db
              .into(_db.tradeTags)
              .insert(
                TradeTagsCompanion.insert(tradeId: tradeId, tagId: mappedTag),
                mode: InsertMode.insertOrIgnore,
              );
        }

        for (final row in listOf('tradeMistakes')) {
          final tradeId = row['tradeId']?.toString();
          final origMistakeId = row['mistakeId']?.toString();
          if (tradeId == null ||
              origMistakeId == null ||
              skippedTradeIds.contains(tradeId)) {
            continue;
          }
          final mappedMistake = mistakeIdMap[origMistakeId] ?? origMistakeId;
          await _db
              .into(_db.tradeMistakes)
              .insert(
                TradeMistakesCompanion.insert(
                  tradeId: tradeId,
                  mistakeId: mappedMistake,
                  estimatedCost: Value(parseOptD(row['estimatedCost'])),
                ),
                mode: InsertMode.insertOrIgnore,
              );
        }

        for (final row in listOf('tradeChecklistItems')) {
          final id = row['id']?.toString();
          final tradeId = row['tradeId']?.toString();
          final label = row['label']?.toString();
          if (id == null ||
              tradeId == null ||
              label == null ||
              skippedTradeIds.contains(tradeId)) {
            continue;
          }
          await _db
              .into(_db.tradeChecklistItems)
              .insertOnConflictUpdate(
                TradeChecklistItemsCompanion.insert(
                  id: id,
                  tradeId: tradeId,
                  label: label,
                  isChecked: Value(row['isChecked'] == true),
                  sortOrder: Value(parseOptI(row['sortOrder']) ?? 0),
                ),
              );
        }

        final existingReviewIds = (await _db.select(_db.dailyReviews).get())
            .map((e) => e.id)
            .toSet();
        for (final row in listOf('dailyReviews')) {
          final id = row['id']?.toString();
          final reviewDate = row['reviewDate']?.toString();
          if (id == null || reviewDate == null) continue;
          if (!syncMerge && existingReviewIds.contains(id)) continue;
          if (existingReviewIds.add(id)) reviewsAdded++;
          await _db
              .into(_db.dailyReviews)
              .insertOnConflictUpdate(
                DailyReviewsCompanion.insert(
                  id: id,
                  accountId: Value(row['accountId']?.toString()),
                  reviewType: Value(row['reviewType']?.toString() ?? 'daily'),
                  reviewDate: reviewDate,
                  marketCondition: Value(row['marketCondition']?.toString()),
                  wentWell: Value(row['wentWell']?.toString()),
                  mistakesSummary: Value(row['mistakesSummary']?.toString()),
                  lessons: Value(row['lessons']?.toString()),
                  nextFocus: Value(row['nextFocus']?.toString()),
                  mood: Value(row['mood']?.toString()),
                  disciplineScore: Value(parseOptI(row['disciplineScore'])),
                  createdAt: parseDt(row['createdAt']),
                  updatedAt: parseDt(row['updatedAt']),
                  deletedAt: Value(parseOptDt(row['deletedAt'])),
                ),
              );
        }

        final existingSettingKeys = (await _db.select(_db.settings).get())
            .map((e) => e.key)
            .toSet();
        for (final row in listOf('settings')) {
          final key = row['key']?.toString();
          final value = row['value']?.toString();
          if (key == null || value == null || key.startsWith('cloud_')) {
            continue;
          }
          if (!syncMerge && existingSettingKeys.contains(key)) continue;
          await _db
              .into(_db.settings)
              .insertOnConflictUpdate(
                SettingsCompanion.insert(
                  key: key,
                  value: value,
                  updatedAt: parseDt(row['updatedAt']),
                ),
              );
        }
      });

      return RestoreSummary(
        schemaVersion: envelope.schemaVersion,
        accountsAdded: accountsAdded,
        tradesAdded: tradesAdded,
        tradesSkipped: tradesSkipped,
        tagsAdded: tagsAdded,
        mistakesAdded: mistakesAdded,
        playbooksAdded: playbooksAdded,
        reviewsAdded: reviewsAdded,
        screenshotsRestored: restoredFiles.length,
      );
    } catch (_) {
      if (staged != null && await staged.exists()) {
        await staged.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<BackupEnvelope> snapshot() => _db.transaction(_buildBackupEnvelope);

  Future<BackupEnvelope> _buildBackupEnvelope() async {
    String? iso(DateTime? d) => d?.toUtc().toIso8601String();
    final data = <String, dynamic>{
      'accounts': (await _db.select(_db.accounts).get())
          .map(
            (r) => {
              'id': r.id,
              'name': r.name,
              'broker': r.broker,
              'marketType': r.marketType,
              'currency': r.currency,
              'startingBalance': r.startingBalance,
              'dailyLossLimit': r.dailyLossLimit,
              'dailyLossLimitPct': r.dailyLossLimitPct,
              'maxTradesPerDay': r.maxTradesPerDay,
              'defaultRiskPct': r.defaultRiskPct,
              'isArchived': r.isArchived,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'accountTransactions': (await _db.select(_db.accountTransactions).get())
          .map(
            (r) => {
              'id': r.id,
              'accountId': r.accountId,
              'type': r.type,
              'amount': r.amount,
              'note': r.note,
              'occurredAt': iso(r.occurredAt),
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'playbooks': (await _db.select(_db.playbooks).get())
          .map(
            (r) => {
              'id': r.id,
              'name': r.name,
              'description': r.description,
              'entryRules': r.entryRules,
              'exitRules': r.exitRules,
              'idealConditions': r.idealConditions,
              'colorHex': r.colorHex,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'playbookExamples': (await _db.select(_db.playbookExamples).get())
          .map(
            (r) => {
              'id': r.id,
              'playbookId': r.playbookId,
              'filePath': r.filePath,
              'caption': r.caption,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'trades': (await _db.select(_db.trades).get())
          .map(
            (r) => {
              'id': r.id,
              'accountId': r.accountId,
              'playbookId': r.playbookId,
              'symbol': r.symbol,
              'market': r.market,
              'sector': r.sector,
              'direction': r.direction,
              'status': r.status,
              'entryPrice': r.entryPrice,
              'exitPrice': r.exitPrice,
              'quantity': r.quantity,
              'lotSize': r.lotSize,
              'quoteRate': r.quoteRate,
              'stopLoss': r.stopLoss,
              'takeProfit': r.takeProfit,
              'entryAt': iso(r.entryAt),
              'exitAt': iso(r.exitAt),
              'brokerage': r.brokerage,
              'stt': r.stt,
              'gst': r.gst,
              'otherCharges': r.otherCharges,
              'slippage': r.slippage,
              'grossPnl': r.grossPnl,
              'netPnl': r.netPnl,
              'rMultiple': r.rMultiple,
              'preMood': r.preMood,
              'postMood': r.postMood,
              'disciplineScore': r.disciplineScore,
              'rationale': r.rationale,
              'notes': r.notes,
              'externalRef': r.externalRef,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'tradeExecutions': (await _db.select(_db.tradeExecutions).get())
          .map(
            (r) => {
              'id': r.id,
              'tradeId': r.tradeId,
              'legType': r.legType,
              'price': r.price,
              'quantity': r.quantity,
              'charges': r.charges,
              'executedAt': iso(r.executedAt),
              'note': r.note,
              'externalFillId': r.externalFillId,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'attachments': (await _db.select(_db.attachments).get())
          .map(
            (r) => {
              'id': r.id,
              'tradeId': r.tradeId,
              'kind': r.kind,
              'filePath': r.filePath,
              'caption': r.caption,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'tags': (await _db.select(_db.tags).get())
          .map(
            (r) => {
              'id': r.id,
              'name': r.name,
              'colorHex': r.colorHex,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'tradeTags': (await _db.select(_db.tradeTags).get())
          .map((r) => {'tradeId': r.tradeId, 'tagId': r.tagId})
          .toList(),
      'mistakes': (await _db.select(_db.mistakes).get())
          .map(
            (r) => {
              'id': r.id,
              'name': r.name,
              'description': r.description,
              'colorHex': r.colorHex,
              'isDefault': r.isDefault,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'tradeMistakes': (await _db.select(_db.tradeMistakes).get())
          .map(
            (r) => {
              'tradeId': r.tradeId,
              'mistakeId': r.mistakeId,
              'estimatedCost': r.estimatedCost,
            },
          )
          .toList(),
      'checklistTemplates': (await _db.select(_db.checklistTemplates).get())
          .map(
            (r) => {
              'id': r.id,
              'name': r.name,
              'playbookId': r.playbookId,
              'isDefault': r.isDefault,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'checklistTemplateItems':
          (await _db.select(_db.checklistTemplateItems).get())
              .map(
                (r) => {
                  'id': r.id,
                  'templateId': r.templateId,
                  'label': r.label,
                  'sortOrder': r.sortOrder,
                  'isRequired': r.isRequired,
                },
              )
              .toList(),
      'tradeChecklistItems': (await _db.select(_db.tradeChecklistItems).get())
          .map(
            (r) => {
              'id': r.id,
              'tradeId': r.tradeId,
              'label': r.label,
              'isChecked': r.isChecked,
              'sortOrder': r.sortOrder,
            },
          )
          .toList(),
      'dailyReviews': (await _db.select(_db.dailyReviews).get())
          .map(
            (r) => {
              'id': r.id,
              'accountId': r.accountId,
              'reviewType': r.reviewType,
              'reviewDate': r.reviewDate,
              'marketCondition': r.marketCondition,
              'wentWell': r.wentWell,
              'mistakesSummary': r.mistakesSummary,
              'lessons': r.lessons,
              'nextFocus': r.nextFocus,
              'mood': r.mood,
              'disciplineScore': r.disciplineScore,
              'createdAt': iso(r.createdAt),
              'updatedAt': iso(r.updatedAt),
              'deletedAt': iso(r.deletedAt),
            },
          )
          .toList(),
      'settings': (await _db.select(_db.settings).get())
          .where((r) => !r.key.startsWith('cloud_'))
          .map(
            (r) => {
              'key': r.key,
              'value': r.value,
              'updatedAt': iso(r.updatedAt),
            },
          )
          .toList(),
    };

    return BackupEnvelope(
      schemaVersion: kBackupSchemaVersion,
      exportedAt: DateTime.now().toUtc().toIso8601String(),
      appVersion: kAppVersion,
      data: data,
    );
  }

  String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _fileStamp(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}_'
      '${d.hour.toString().padLeft(2, '0')}${d.minute.toString().padLeft(2, '0')}';
}
