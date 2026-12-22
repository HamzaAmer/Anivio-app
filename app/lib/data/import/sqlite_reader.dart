import 'dart:convert';
import 'dart:typed_data';

/// Minimal read-only SQLite file reader (feature/import-sync).
///
/// Only what the Anime Cloud legacy backup needs: read the `Favor`, `Seen`
/// and `lastSeenArray` tables out of a `.sqlite` file downloaded on-device.
/// Pure Dart, no dependency, no writes.
///
/// Supported: rowid tables, UTF-8 text, table leaf (0x0D) and interior
/// (0x05) b-tree pages, overflow payloads are *skipped* (rows whose payload
/// does not fit on one page are counted in [SqliteTable.skippedRows] rather
/// than read — the Cloud backup rows are a few dozen bytes, so this never
/// triggers for a real backup, and skipping beats crashing).
///
/// Anything unexpected (bad magic, truncated file, non-UTF-8 text,
/// unsupported page type, reserved serial types) throws [SqliteException].
/// Callers turn that into "backup could not be read" and fall back to the
/// server lists.

class SqliteException implements Exception {
  SqliteException(this.message);
  final String message;
  @override
  String toString() => 'SqliteException($message)';
}

class SqliteTable {
  SqliteTable(this.name, this.columns, this.rows, {this.skippedRows = 0});
  final String name;
  final List<String> columns;

  /// One row per map. Values are int, double, String, Uint8List, or null.
  /// The rowid is always present under '_rowid'.
  final List<Map<String, dynamic>> rows;
  final int skippedRows;
}

class SqliteReader {
  /// Reads [wanted] tables (by exact name) from [bytes].
  /// Missing tables are simply absent from the result.
  static Map<String, SqliteTable> readTables(
    Uint8List bytes,
    List<String> wanted,
  ) {
    final reader = _Reader(bytes);
    final schema = reader.readSchema();
    final out = <String, SqliteTable>{};
    for (final entry in schema.entries) {
      if (!wanted.contains(entry.key)) continue;
      out[entry.key] = reader.readTable(
        entry.key,
        entry.value.$1,
        entry.value.$2,
      );
    }
    return out;
  }
}

class _Reader {
  _Reader(this.bytes) {
    if (bytes.length < 100) {
      throw SqliteException('File too short to be a SQLite database.');
    }
    const magic = 'SQLite format 3\x00';
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic.codeUnitAt(i)) {
        throw SqliteException('Not a SQLite database file.');
      }
    }
    final rawPageSize = _u16(16);
    _pageSize = rawPageSize == 1 ? 65536 : rawPageSize;
    if (_pageSize <= 0 || (_pageSize & (_pageSize - 1)) != 0) {
      throw SqliteException('Invalid page size in SQLite header.');
    }
    _reserved = bytes[20];
    if (_u32(56) != 1) {
      throw SqliteException('Unsupported SQLite text encoding (only UTF-8).');
    }
    _usableSize = _pageSize - _reserved;
    if (_usableSize < 480) throw SqliteException('Invalid usable page size.');
  }

  final Uint8List bytes;
  late final int _pageSize;
  late final int _reserved;
  late final int _usableSize;

  int _u16(int offset) => (bytes[offset] << 8) | bytes[offset + 1];
  int _u32(int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];

  int _pageOffset(int pageNo) {
    if (pageNo < 1) throw SqliteException('Invalid page number $pageNo.');
    final offset = (pageNo - 1) * _pageSize;
    if (offset < 0 || offset + _pageSize > bytes.length) {
      throw SqliteException('Database page $pageNo is outside the file.');
    }
    return offset;
  }

  /// name -> (rootPage, createSql) for every table in sqlite_master.
  /// sqlite_master columns are (type, name, tbl_name, rootpage, sql),
  /// which the raw record parser exposes as c0..c4.
  Map<String, (int, String)> readSchema() {
    final rows = _walkTableBTree(1, const [
      'type',
      'name',
      'tbl_name',
      'rootpage',
      'sql',
    ]);
    final out = <String, (int, String)>{};
    for (final row in rows) {
      if (row['c0'] != 'table') continue;
      final name = row['c1'];
      final rootPage = row['c3'];
      final sql = row['c4'];
      if (name is String && rootPage is int && sql is String) {
        out[name] = (rootPage, sql);
      }
    }
    return out;
  }

  SqliteTable readTable(String name, int rootPage, String createSql) {
    final parsed = _parseCreateTable(createSql);
    final rows = _walkTableBTree(rootPage, parsed.$1);
    var skipped = 0;
    final mapped = <Map<String, dynamic>>[];
    for (final raw in rows) {
      if (raw.containsKey('__skipped__')) {
        skipped++;
        continue;
      }
      final row = <String, dynamic>{'_rowid': raw['_rowid']};
      for (var i = 0; i < parsed.$1.length; i++) {
        var value = raw['c$i'];
        // INTEGER PRIMARY KEY columns are stored as NULL; their value is
        // the rowid (this is how the backup's `id` columns behave).
        if (value == null && parsed.$2.contains(i)) value = raw['_rowid'];
        row[parsed.$1[i]] = value;
      }
      mapped.add(row);
    }
    return SqliteTable(name, parsed.$1, mapped, skippedRows: skipped);
  }

  /// Parses `CREATE TABLE ... (col defs)` into (column names, indexes of
  /// INTEGER PRIMARY KEY columns). Returns ([], {}) when unparseable; the
  /// caller then falls back to positional `c0..cn` names.
  (List<String>, Set<int>) _parseCreateTable(String sql) {
    try {
      final open = sql.indexOf('(');
      final close = sql.lastIndexOf(')');
      if (open < 0 || close <= open) return (const [], const {});
      final inner = sql.substring(open + 1, close);
      final parts = <String>[];
      var depth = 0;
      var start = 0;
      for (var i = 0; i < inner.length; i++) {
        final ch = inner[i];
        if (ch == '(') depth++;
        if (ch == ')') depth--;
        if (ch == ',' && depth == 0) {
          parts.add(inner.substring(start, i));
          start = i + 1;
        }
      }
      parts.add(inner.substring(start));
      final names = <String>[];
      final ipk = <int>{};
      for (final part in parts) {
        final def = part.trim();
        if (def.isEmpty) continue;
        final first = def.split(RegExp(r'\s+')).first;
        final upper = first.toUpperCase();
        // Skip table constraints (PRIMARY KEY (...), FOREIGN KEY, ...).
        if (upper == 'PRIMARY' ||
            upper == 'FOREIGN' ||
            upper == 'UNIQUE' ||
            upper == 'CHECK' ||
            upper == 'CONSTRAINT' ||
            upper == 'EXCLUDE') {
          continue;
        }
        final name = first.replaceAll(RegExp("^['\"`\\[]|['\"`\\]]\$"), '');
        final idx = names.length;
        names.add(name);
        if (RegExp(
          r'\bINTEGER\s+PRIMARY\s+KEY\b',
          caseSensitive: false,
        ).hasMatch(def)) {
          ipk.add(idx);
        }
      }
      return (names, ipk);
    } catch (_) {
      return (const [], const {});
    }
  }

  /// Walks a table b-tree and returns raw rows: {'_rowid': int,
  /// 'c0': value, ...} plus {'__skipped__': true} for overflow rows.
  List<Map<String, dynamic>> _walkTableBTree(
    int rootPage,
    List<String> columns,
  ) {
    final rows = <Map<String, dynamic>>[];
    _walkTablePage(rootPage, rows);
    return rows;
  }

  void _walkTablePage(int pageNo, List<Map<String, dynamic>> rows) {
    final base = _pageOffset(pageNo);
    final header = base + (pageNo == 1 ? 100 : 0);
    final type = bytes[header];
    if (type == 0x0d) {
      // Leaf table page.
      final cellCount = _u16At(header + 3);
      final ptrBase = header + 8;
      for (var i = 0; i < cellCount; i++) {
        final cellOffset = base + _u16At(ptrBase + i * 2);
        final row = _parseLeafCell(cellOffset);
        if (row != null) rows.add(row);
      }
    } else if (type == 0x05) {
      // Interior table page: visit children in order, then the rightmost.
      final cellCount = _u16At(header + 3);
      final ptrBase = header + 12;
      for (var i = 0; i < cellCount; i++) {
        final cellOffset = base + _u16At(ptrBase + i * 2);
        final child = _u32At(cellOffset);
        _walkTablePage(child, rows);
      }
      final rightmost = _u32At(header + 8);
      if (rightmost != 0) _walkTablePage(rightmost, rows);
    } else {
      throw SqliteException(
        'Unsupported b-tree page type 0x${type.toRadixString(16)}.',
      );
    }
  }

  int _u16At(int offset) => (bytes[offset] << 8) | bytes[offset + 1];
  int _u32At(int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];

  /// Parses one leaf cell. Returns null (skipped) when the payload
  /// overflows the page; rows are small in the Cloud backup.
  Map<String, dynamic>? _parseLeafCell(int offset) {
    final payloadLenRes = _varint(offset);
    final payloadLen = payloadLenRes.$1;
    var p = payloadLenRes.$2;
    final rowidRes = _varint(p);
    final rowid = rowidRes.$1;
    p = rowidRes.$2;
    // Max bytes of payload stored on the page (table b-tree leaf).
    final maxLocal = _usableSize - 35;
    if (payloadLen > maxLocal) return {'__skipped__': true};
    if (p + payloadLen > bytes.length) {
      throw SqliteException('Cell payload runs past the end of the file.');
    }
    final payload = bytes.sublist(p, p + payloadLen);
    return _parseRecord(payload, rowid);
  }

  Map<String, dynamic> _parseRecord(Uint8List payload, int rowid) {
    final headerLenRes = _varintAt(payload, 0);
    final headerLen = headerLenRes.$1;
    var p = headerLenRes.$2;
    final serialTypes = <int>[];
    while (p < headerLen) {
      final res = _varintAt(payload, p);
      serialTypes.add(res.$1);
      p = res.$2;
    }
    final row = <String, dynamic>{'_rowid': rowid};
    var body = headerLen;
    for (var i = 0; i < serialTypes.length; i++) {
      final serial = serialTypes[i];
      final size = _serialSize(serial);
      if (size < 0) throw SqliteException('Reserved serial type $serial.');
      if (body + size > payload.length) {
        throw SqliteException('Record value runs past the end of the payload.');
      }
      row['c$i'] = _serialValue(serial, payload.sublist(body, body + size));
      body += size;
    }
    return row;
  }

  int _serialSize(int serial) {
    switch (serial) {
      case 0:
        return 0;
      case 1:
        return 1;
      case 2:
        return 2;
      case 3:
        return 3;
      case 4:
        return 4;
      case 5:
        return 6;
      case 6:
      case 7:
        return 8;
      case 8:
      case 9:
        return 0;
      case 10:
      case 11:
        return -1;
      default:
        return serial >= 12 ? (serial - 12) ~/ 2 : -1;
    }
  }

  dynamic _serialValue(int serial, Uint8List data) {
    switch (serial) {
      case 0:
        return null;
      case 8:
        return 0;
      case 9:
        return 1;
      case 7:
        return ByteData.sublistView(data).getFloat64(0);
      case 1:
      case 2:
      case 3:
      case 4:
      case 5:
      case 6:
        var value = data.isNotEmpty && data[0] & 0x80 != 0 ? -1 : 0;
        for (final byte in data) {
          value = (value << 8) | byte;
        }
        return value;
      default:
        if (serial >= 13 && serial.isOdd) {
          return utf8.decode(data);
        }
        if (serial >= 12 && serial.isEven) {
          return Uint8List.fromList(data);
        }
        throw SqliteException('Unknown serial type $serial.');
    }
  }

  /// SQLite varint: up to 8 bytes of 7 bits, then an optional 9th byte of
  /// 8 bits. Returns (value, offset after the varint).
  (int, int) _varint(int offset) {
    var value = 0;
    var p = offset;
    for (var i = 0; i < 8; i++) {
      if (p >= bytes.length) {
        throw SqliteException('Varint runs past the file.');
      }
      final byte = bytes[p++];
      if (byte & 0x80 == 0) return ((value << 7) | byte, p);
      value = (value << 7) | (byte & 0x7f);
    }
    if (p >= bytes.length) throw SqliteException('Varint runs past the file.');
    return ((value << 8) | bytes[p++], p);
  }

  (int, int) _varintAt(Uint8List buf, int offset) {
    var value = 0;
    var p = offset;
    for (var i = 0; i < 8; i++) {
      if (p >= buf.length) {
        throw SqliteException('Varint runs past the record.');
      }
      final byte = buf[p++];
      if (byte & 0x80 == 0) return ((value << 7) | byte, p);
      value = (value << 7) | (byte & 0x7f);
    }
    if (p >= buf.length) throw SqliteException('Varint runs past the record.');
    return ((value << 8) | buf[p++], p);
  }
}
