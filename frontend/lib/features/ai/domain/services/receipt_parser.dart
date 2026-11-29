import 'dart:math' as math;

import 'package:finance_app/features/finance/domain/entities/entry_kind.dart';

class ReceiptLineItem {
  const ReceiptLineItem(this.name, this.amount, {this.quantity, this.unitPrice});
  final String name;
  final double amount;
  final double? quantity, unitPrice;
}

(double?, double?) _quantity(String line, List<double> vals) {
  if (vals.length >= 2) {
    final unit = vals[vals.length - 2], amount = vals.last;
    final count = amount / unit;
    if (unit <= amount && count == count.roundToDouble() && count <= 99) return (count, unit);
  }
  final m = RegExp(r'(?<![\d.,])(\d{1,3})\s*[xX*]\s*[\d.,]+').firstMatch(line);
  final n = int.tryParse(m?[1] ?? '') ?? 0;
  if (n > 0 && vals.isNotEmpty) return (n.toDouble(), (vals.last / n).roundToDouble());
  return (null, null);
}

class ParsedReceipt {
  ParsedReceipt(
      {this.merchant,
      this.address,
      this.vat,
      this.vatRate,
      this.receiptType,
      this.total,
      this.date,
      this.items = const [],
      this.confidence = 0,
      this.checks = const [],
      this.kind = EntryKind.expense});
  final String? merchant, address, receiptType;
  final double? vat, vatRate;
  final EntryKind kind;
  final double? total;
  final DateTime? date;
  final List<ReceiptLineItem> items;
  final double confidence;
  final List<String> checks;

  String get note => merchant != null && items.isNotEmpty
      ? '$merchant: ${items.take(3).map((i) => i.name).join(', ')}'
      : merchant ?? items.take(3).map((i) => i.name).join(', ');
}

const _fee = ['phi dich vu', 'service charge', 'phu thu'];
const _staff = ['nhan vien', 'thu ngan', 'ban so', 'so ban', 'khu vuc', 'so khach'];
// dòng thuế chỉ để thông báo, giá đã gồm thuế thì không cộng thêm
const _included = ['da bao gom', 'bao gom', 'da gom', 'gia da', 'included', 'incl'];
final _addressPrefix = RegExp(r'^\s*(dia chi|d/c|dc|add(ress)?)\s*[:.\-]?\s*');
final _addressWords = RegExp(
    r'\b(so|duong|pho|ngo|hem|kiet|phuong|quan|huyen|xa|thi tran|tp|thanh pho|tinh|ward|district|street|p\.|q\.|tt\.)(?![a-z])');
final _vatLine = RegExp(r'(?<![a-z])(vat|thue gtgt|thue(?! (phong|nha|xe|mat bang))|tax)(?![a-z])');
final _time = RegExp(r'(?<!\d)([01]?\d|2[0-3])\s*[:h]\s*([0-5]\d)(?::[0-5]\d)?(?!\d)');

// loại hóa đơn theo từ khóa đặc trưng, giống bên máy chủ; tên loại trùng tên danh mục mặc định
const receiptTypes = <String, List<String>>{
  'Ăn uống': [
    'nha hang',
    'quan an',
    'cafe',
    'ca phe',
    'coffee',
    'tra sua',
    'milk tea',
    'pho',
    'bun',
    'com',
    'banh mi',
    'lau',
    'nuong',
    'buffet',
    'pizza',
    'do uong',
    'highlands',
    'phuc long',
    'katinat',
    'starbucks',
    'kfc',
    'lotteria',
    'jollibee',
    'gong cha',
    'the coffee house',
    'trung nguyen',
    'an uong',
    'food',
    'ban so',
    'so ban',
    'bia',
    'heineken',
    'tiger',
    'ruou',
    'ruou vang',
    'nuoc cam',
    'nuoc chanh',
    'nuoc ngot',
    'sinh to',
    'tra gung',
    'tra da',
    'tra dao',
    'khan lanh',
    'bo kho',
    'hai san',
    'ga phe'
  ],
  'Sức khỏe': [
    'nha thuoc',
    'quay thuoc',
    'pharmacity',
    'long chau',
    'an khang',
    'thuoc',
    'benh vien',
    'phong kham',
    'nha khoa',
    'kham benh',
    'xet nghiem',
    'y te',
    'vitamin',
    'pharmacy',
    'hospital',
    'clinic'
  ],
  'Đi lại': [
    'xang',
    'petrolimex',
    'pvoil',
    'dau diesel',
    'grab',
    'taxi',
    've xe',
    'gui xe',
    'bai do',
    'vetc',
    'phi duong bo',
    'sua xe',
    'rua xe',
    'be group',
    'xanh sm',
    'parking'
  ],
  'Sinh hoạt': [
    'sieu thi',
    'winmart',
    'bach hoa xanh',
    'coopmart',
    'co.opmart',
    'co.op',
    'circle k',
    '7-eleven',
    'gs25',
    'familymart',
    'ministop',
    'tap hoa',
    'tien dien',
    'evn',
    'nuoc sach',
    'cap nuoc',
    'internet',
    'viettel',
    'vnpt',
    'fpt',
    'gas',
    'aeon',
    'lotte mart',
    'go!',
    'big c',
    'mm mega'
  ],
  'Nhà cửa': ['tien nha', 'thue phong', 'tien phong', 'noi that', 'ikea', 'vat lieu', 'sua chua nha', 'dien may'],
  'Bản thân': [
    'quan ao',
    'thoi trang',
    'uniqlo',
    'my pham',
    'guardian',
    'hasaki',
    'cat toc',
    'spa',
    'nail',
    'gym',
    'fahasa',
    'nha sach',
    'cgv',
    'lotte cinema',
    've xem phim',
    'giay dep'
  ],
  'Con cái': ['hoc phi', 'mam non', 'sua bot', 'bim', 'ta giay', 'do choi', 'kids', 'tre em'],
  'Lương': ['phieu luong', 'bang luong', 'thuc linh', 'luong thuc nhan'],
  'Thu nhập khác': ['hoan tien', 'tien hoan', 'refund', 'nhan chuyen khoan', 'nhan tien tu'],
};
const _incomeTypes = {'Lương', 'Thu nhập khác'};

String _dots(String f) => f.replaceAll(RegExp(r'\s*\.\s*'), '.');

bool _looksLikeAddress(String ln) {
  final f = receiptKey(ln);
  // "49 Lý Thường Kiệt, Q.4": số nhà rồi tên đường, OCR hay đọc "Q.4" thành "0.4"
  final street = RegExp(r'^\d{1,4}[a-z]?(/\d+)?\s+[a-z]').hasMatch(f);
  return _addressPrefix.hasMatch(f) ||
      ((_addressWords.hasMatch(f) || street) && (ln.contains(',') || ln.contains(' - ')) && receiptAmounts(ln).isEmpty);
}

String? _address(List<String> lines, String? merchant) {
  for (final ln in lines.take(10)) {
    if (merchant != null && ln.startsWith(merchant)) continue;
    final f = receiptKey(ln);
    final prefix = _addressPrefix.firstMatch(f);
    if (prefix == null && RegExp(r'\b(dt|tel|hotline|mst|ma so thue)\b').hasMatch(f)) continue;
    if (_looksLikeAddress(ln)) {
      // bỏ dấu không đổi độ dài chuỗi nên cắt bản gốc theo vị trí trên bản bỏ dấu
      final value = ln.substring(prefix?.end ?? 0).replaceAll(RegExp(r'^[\s\-*:=#]+|[\s\-*:=#]+$'), '');
      return value.isEmpty ? null : value;
    }
  }
  return null;
}

/// Đếm từ khóa đặc trưng, tên quán nặng gấp 3 lần một dòng thường.
String? receiptType(List<String> lines, String? merchant, EntryKind kind) {
  final scores = <String, double>{};
  final all = [if (merchant != null) merchant, ...lines.take(40)];
  for (var i = 0; i < all.length; i++) {
    final isMerchant = merchant != null && i == 0;
    // địa chỉ có "Phố", "Quận" bỏ dấu giống "phở", "quán"
    if (!isMerchant && _looksLikeAddress(all[i])) continue;
    final f = ' ${_dots(receiptKey(all[i])).replaceAll(RegExp(r'[^\w.!\-]+'), ' ')} ';
    for (final MapEntry(key: name, value: keys) in receiptTypes.entries) {
      if (_incomeTypes.contains(name) != (kind == EntryKind.income)) continue;
      final hits = keys.where((k) => f.contains(' $k ')).length;
      if (hits > 0) scores[name] = (scores[name] ?? 0) + (isMerchant ? 3 : 1) * hits;
    }
  }
  if (scores.isEmpty) return null;
  return scores.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}

(int, int)? _timeOf(List<String> lines) {
  // giờ hay in ở dòng riêng: "Giờ: 14:35"
  for (final ln in lines) {
    final f = receiptKey(ln);
    final t = _time.firstMatch(f);
    if (t != null && RegExp(r'\b(gio|time|luc|thoi gian|vao|ra)\b').hasMatch(f)) {
      return (int.parse(t[1]!), int.parse(t[2]!));
    }
  }
  return null;
}

const _from = 'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ';
const _to = 'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';

String receiptKey(String line) {
  final b = StringBuffer();
  for (final ch in line.toLowerCase().split('')) {
    final i = _from.indexOf(ch);
    b.write(i >= 0 ? _to[i] : ch);
  }
  return b.toString().replaceAllMapped(RegExp(r'(?<=[a-z])0|0(?=[a-z])'), (_) => 'o');
}

const _totalKeys = <(String, int)>[
  ('tong thanh toan', 0),
  ('tong tien thanh toan', 0),
  ('khach phai tra', 0),
  ('khach can tra', 0),
  ('can thanh toan', 0),
  ('phai thanh toan', 0),
  ('grand total', 0),
  ('amount due', 0),
  ('tong cong', 1),
  ('thanh toan', 1),
  ('total', 1),
  ('phai tra', 1),
  ('tong tien', 2),
  ('tong', 3),
  ('cong', 4),
];
const _subtotal = ['tong tien hang', 'tam tinh', 'subtotal', 'cong tien hang', 'tien hang'];
const _cash = ['tien khach dua', 'khach dua', 'tien nhan', 'khach tra', 'cash', 'tien mat'];
// không có "phiếu thu" vì phiếu thu đưa cho người trả tiền, vẫn là khoản chi
const _incomeMarkers = [
  'hoan tien',
  'tien hoan',
  'hoan tra',
  'refund',
  'ban da nhan',
  'nhan tien tu',
  'nhan chuyen khoan',
  'ghi co',
  'phieu luong',
  'bang luong',
  'thuc linh',
  'luong thuc nhan',
];

EntryKind receiptKind(List<String> lines) {
  final text = lines.map(receiptKey).join(' ');
  return _incomeMarkers.any(text.contains) ? EntryKind.income : EntryKind.expense;
}

const _change = ['tien thua', 'tien thoi', 'thoi lai', 'tra lai khach', 'tien tra lai', 'change'];
const _notItem = ['giam gia', 'chiet khau', 'discount', 'vat', 'thue', 'khuyen mai', 'phi dich vu', 'service'];
const _discount = ['giam gia', 'chiet khau', 'khuyen mai', 'discount'];
const _header = ['ten hang', 'don gia', 'thanh tien', 't.tien', 'd.gia', 'sl ', 'mat hang', 'so luong'];
const _notMerchant = [
  'gio vao',
  'gio ra',
  'ban so',
  'khu vuc',
  'dia chi',
  'dc:',
  'd/c',
  'dt:',
  'dt ',
  'tel',
  'hotline',
  'mst',
  'ma so thue',
  'hoa don',
  'phieu',
  'so hd',
  'ngay',
  'thu ngan',
  'nhan vien',
  'ban hang',
  'www',
  'http'
];
const knownMerchants = [
  'circle k',
  'winmart',
  'bach hoa xanh',
  'highlands',
  'phuc long',
  'co.opmart',
  'coopmart',
  'co.op',
  '7-eleven',
  'gs25',
  'familymart',
  'ministop',
  'lotte',
  'aeon',
  'big c',
  'go!',
  'mm mega',
  'kfc',
  'lotteria',
  'jollibee',
  'pharmacity',
  'long chau',
  'an khang',
  'the coffee house',
  'starbucks',
  'katinat',
  'guardian',
  'dien may xanh',
  'the gioi di dong',
  'fahasa',
  'uniqlo',
  'pho thin',
  'gong cha'
];

final _num = RegExp(r'(?<![\w.,])(\d{1,3}(?:[.,]\d{3})+|\d{4,9})(?:[.,]0{1,2})?\s*(?:đ|d|vnd|vnđ|dong)?(?![\w])',
    caseSensitive: false);

String cleanOcrNumbers(String line) {
  const map = {'O': '0', 'o': '0', 'D': '0', 'l': '1', 'I': '1', '|': '1', 'S': '5', 'B': '8', 'Z': '2'};
  var out = line.replaceAllMapped(RegExp(r'[0-9OolI|SBZD][0-9OolI|SBZD.,]{2,}[0-9OolI|SBZD]'), (m) {
    final tok = m[0]!;
    if (!tok.contains(RegExp(r'\d'))) return tok;
    final fixed = tok.split('').map((c) => map[c] ?? c).join();
    return RegExp(r'^(\d{1,3}(?:[.,]\d{3})+|\d{4,})$').hasMatch(fixed) ? fixed : tok;
  });
  out = out.replaceAllMapped(RegExp(r'(\d)\s+([.,])\s*(\d{3})(?!\d)'), (m) => '${m[1]}${m[2]}${m[3]}');
  out = out.replaceAllMapped(RegExp(r'(\d)([.,])\s+(\d{3})(?!\d)'), (m) => '${m[1]}${m[2]}${m[3]}');
  out = out.replaceAllMapped(RegExp(r'(?<![\d.,])(\d{1,3}) (\d{3})(?![\d.,]| ?x)'), (m) => '${m[1]}.${m[2]}');
  // chữ "đ" cuối số hay bị đọc thành 0 hoặc 6: "318.0006" là "318.000đ"
  out = out.replaceAllMapped(RegExp(r'(?<![\d.,])(\d{1,3}(?:[.,]\d{3})+)\d(?![\d.,])'), (m) => m[1]!);
  return out;
}

List<double> receiptAmounts(String line) {
  final out = <double>[];
  for (final m in _num.allMatches(line)) {
    final raw = m[1]!;
    final grouped = RegExp(r'^\d{1,3}([.,]\d{3})+$').hasMatch(raw);
    if (!grouped && raw.length >= 9) continue;
    final v = double.parse(raw.replaceAll(RegExp(r'[.,]'), ''));
    if (v >= 500 && v <= 5e9) out.add(v);
  }
  return out;
}

double _similarity(String a, String b) {
  if (a == b) return 1;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      cur[j] = math.min(math.min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
    }
    prev = cur;
  }
  return 1 - prev[b.length] / math.max(a.length, b.length);
}

bool _has(String f, List<String> keys, {bool fuzzy = false}) {
  if (keys.any(f.contains)) return true;
  if (!fuzzy) return false;
  // bỏ dấu câu dính vào chữ, "thua:" vẫn phải khớp "tien thua"
  final words = f.replaceAll(RegExp(r'[^\w\s]'), ' ').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  for (final k in keys) {
    final n = k.split(' ').length;
    if (k.length < 7) continue;
    for (var i = 0; i + n <= words.length; i++) {
      if (_similarity(words.sublist(i, i + n).join(' '), k) >= 0.8) return true;
    }
  }
  return false;
}

DateTime? _parseDate(List<String> lines) {
  final now = DateTime.now();
  final patterns = [
    (RegExp(r'(?<!\d)(\d{1,2})\s*[/\-.]\s*(\d{1,2})\s*[/\-.]\s*(\d{4}|\d{2})(?!\d)'), true),
    (RegExp(r'(?<!\d)(\d{4})\s*[/\-.]\s*(\d{1,2})\s*[/\-.]\s*(\d{1,2})(?!\d)'), false),
    (RegExp(r'ngay\s*(\d{1,2})\s*thang\s*(\d{1,2})\s*nam\s*(\d{4})'), true),
  ];
  for (final ln in lines) {
    final f = receiptKey(ln);
    for (final (pat, dmy) in patterns) {
      for (final m in pat.allMatches(f)) {
        final a = int.parse(m[1]!), b = int.parse(m[2]!), c = int.parse(m[3]!);
        var (d, mth, y) = dmy ? (a, b, c) : (c, b, a);
        if (y < 100) y += 2000;
        if (y < 2000 || y > now.year + 1 || mth < 1 || mth > 12 || d < 1 || d > 31) continue;
        final date = DateTime(y, mth, d);
        if (date.month != mth) continue;
        final t = RegExp(r'(\d{1,2})[:h](\d{2})').firstMatch(f.substring(m.end, math.min(f.length, m.end + 12)));
        if (t != null && int.parse(t[1]!) < 24 && int.parse(t[2]!) < 60) {
          return DateTime(y, mth, d, int.parse(t[1]!), int.parse(t[2]!));
        }
        return date;
      }
    }
  }
  return null;
}

String? _merchant(List<String> lines) {
  String strip(String s) => s.replaceAll(RegExp(r'^[\s\-*:=#]+|[\s\-*:=#]+$'), '');
  final top = lines.take(8).toList();
  for (final ln in top) {
    // OCR hay tách "CO.OP" thành "CO. OP"
    if (knownMerchants.any(_dots(receiptKey(ln)).contains)) {
      return strip(ln).replaceAll(RegExp(r'\s*\.\s*(?=\w)'), '.');
    }
  }
  for (final ln in top.take(5)) {
    final f = receiptKey(ln);
    if (RegExp(r'[a-z]').allMatches(f).length >= 3 &&
        receiptAmounts(ln).isEmpty &&
        !_has(f, _notMerchant) &&
        !RegExp(r'\d{5,}').hasMatch(ln) &&
        !_looksLikeAddress(ln)) {
      return strip(ln);
    }
  }
  return null;
}

ParsedReceipt parseReceipt(String text) {
  final lines = [
    for (final l in text.split('\n'))
      if (l.trim().isNotEmpty) cleanOcrNumbers(l.trim())
  ];
  final merchant = _merchant(lines);
  final kind = receiptKind(lines);
  double? cash, change, subtotal, discount, vat, vatRate;
  var fee = 0.0;
  var vatIncluded = false;
  final candidates = <(int rank, double value)>[];
  var firstSummary = lines.length;
  for (var i = 0; i < lines.length; i++) {
    final f = receiptKey(lines[i]);
    var vals = receiptAmounts(lines[i]);
    if (vals.isEmpty && i + 1 < lines.length && !RegExp(r'[a-z]{3}').hasMatch(receiptKey(lines[i + 1]))) {
      vals = receiptAmounts(lines[i + 1]);
    }
    // dòng tiêu đề bảng "Tên hàng SL Đ.Giá" gần giống "tiền hàng", không được coi là dòng tổng
    if (vals.isEmpty && _has('$f ', _header)) continue;
    // "Tên nhân viên" gần giống "tiền nhận", "Bàn số" không phải dòng tiền
    if (_has(f, _staff)) continue;
    // khớp gần đúng mà dòng không có số tiền thì chưa chắc là dòng tổng kết
    final exact = _has(f, _change) || _has(f, _cash) || _has(f, _subtotal);
    final fz = !exact && vals.isNotEmpty;
    if (_has(f, _change, fuzzy: fz)) {
      if (vals.isNotEmpty) change = vals.last;
      firstSummary = math.min(firstSummary, i);
      continue;
    }
    if (_has(f, _cash, fuzzy: fz) && !_has(f, ['thanh toan bang', 'hinh thuc'])) {
      if (vals.isNotEmpty) cash = vals.last;
      firstSummary = math.min(firstSummary, i);
      continue;
    }
    if (_has(f, _subtotal, fuzzy: fz)) {
      if (vals.isNotEmpty) subtotal = vals.last;
      firstSummary = math.min(firstSummary, i);
      continue;
    }
    if (_vatLine.hasMatch(f) && !_has(f, _discount)) {
      final p = RegExp(r'(\d{1,2}(?:[.,]\d)?)\s*%').firstMatch(f);
      if (p != null) vatRate = double.parse(p[1]!.replaceAll(',', '.'));
      if (vals.isNotEmpty) vat = vals.last;
      vatIncluded = vatIncluded || _has(f, _included);
      if (i > 2) firstSummary = math.min(firstSummary, i);
      continue;
    }
    if (_has(f, _fee) && vals.isNotEmpty) {
      fee += vals.last;
      if (i > 2) firstSummary = math.min(firstSummary, i);
      continue;
    }
    // OCR hay méo chữ "giảm giá" thành "giás gia", bỏ sót thì tổng bị tính trước giảm giá
    if (_has(f, _notItem) || _has(f, _discount, fuzzy: true)) {
      if (_has(f, _discount, fuzzy: true) && vals.isNotEmpty) discount = (discount ?? 0) + vals.last;
      if (i > 2) firstSummary = math.min(firstSummary, i);
      continue;
    }
    final ranks = [
      for (final (key, rank) in _totalKeys)
        if (RegExp('(?<![a-z])${RegExp.escape(key)}(?![a-z])').hasMatch(f)) rank,
      // "rổng công" vẫn là "tổng cộng", không để nó rơi xuống hạng thấp chỉ vì khớp chữ "cong"
      for (final (key, rank) in _totalKeys)
        if (rank <= 1 && _has(f, [key], fuzzy: true)) rank,
    ];
    if (ranks.isNotEmpty && vals.isNotEmpty) {
      candidates.add((ranks.reduce(math.min), vals.last));
      firstSummary = math.min(firstSummary, i);
    }
  }

  final items = <ReceiptLineItem>[];
  var start = 0;
  for (var i = 0; i < firstSummary; i++) {
    if (_has('${receiptKey(lines[i])} ', _header)) start = i + 1;
  }
  String? pending;
  for (final ln in lines.sublist(math.min(start, firstSummary), firstSummary)) {
    final f = receiptKey(ln);
    final vals = receiptAmounts(ln);
    var name = ln.replaceAll(RegExp(r'[\d.,]+\s*(đ|d|vnd)?\s*$', caseSensitive: false), '').trim();
    name = name
        .replaceAll(RegExp(r'\s+\d+\s*[xX*]?\s*[\d.,]*\s*$'), '')
        .replaceAll(RegExp(r'^[\s.:\-*]+|[\s.:\-*]+$'), '');
    final hasText = RegExp(r'[a-z]').allMatches(f).length >= 2;
    if (_has(f, [..._notMerchant, ..._notItem]) ||
        (merchant != null && ln.startsWith(merchant)) ||
        RegExp(r'^[\-=_*. ]+$').hasMatch(ln)) {
      pending = null;
      continue;
    }
    final (qty, unit) = _quantity(ln, vals);
    if (vals.isNotEmpty && hasText && name.replaceAll(RegExp(r'[^A-Za-zÀ-ỹ]'), '').length >= 2) {
      items.add(ReceiptLineItem(name, vals.last, quantity: qty, unitPrice: unit));
      pending = null;
    } else if (vals.isNotEmpty && pending != null) {
      items.add(ReceiptLineItem(pending, vals.last, quantity: qty, unitPrice: unit));
      pending = null;
    } else if (hasText && vals.isEmpty) {
      pending = ln.replaceAll(RegExp(r'^[\s.:\-*]+|[\s.:\-*]+$'), '');
    }
  }
  final itemsSum = items.fold<double>(0, (s, i) => s + i.amount);

  final sources = <(String, double, double)>[];
  if (candidates.isNotEmpty) {
    final best = candidates.map((c) => c.$1).reduce(math.min);
    for (final (rank, v) in candidates) {
      if (rank == best) sources.add(('dòng TỔNG', v, rank <= 1 ? 3 : 2));
    }
  }
  if (cash != null && change != null && cash > change) sources.add(('tiền khách đưa − tiền thừa', cash - change, 2));
  // thuế và phí dịch vụ cộng thêm vào tiền hàng, trừ khi giá đã gồm thuế
  final extra = fee + (vatIncluded ? 0 : vat ?? 0);
  final plus = extra > 0 ? ' + VAT/phí' : '';
  if (subtotal != null) {
    sources.add((
      '${discount != null ? 'tổng tiền hàng − giảm giá' : 'tổng tiền hàng'}$plus',
      subtotal - (discount ?? 0) + extra,
      discount != null || extra > 0 ? 2 : 1.5
    ));
  }
  if (items.length >= 2) sources.add(('tổng các dòng hàng$plus', itemsSum - (discount ?? 0) + extra, 1.5));

  List<(double, double)> variants(double v) {
    final out = [(v, 1.0)];
    if (v >= 10000 && v % 500 != 0) {
      final digits = v.round().toString();
      final tail = digits.substring(digits.length - 3).replaceAll(RegExp('[3689]'), '0');
      if (tail != digits.substring(digits.length - 3)) {
        out.add((double.parse(digits.substring(0, digits.length - 3) + tail), 0.9));
      }
      out.add(((v / 1000).round() * 1000.0, 0.8));
    }
    return out;
  }

  // hai nguồn độc lập khớp đúng từng đồng thì tin luôn, không "sửa" số lẻ do VAT thành số tròn
  final exact = <double, Set<String>>{};
  for (final (name, v, _) in sources) {
    (exact[v.roundToDouble()] ??= {}).add(name);
  }
  final agreed = exact.values.any((names) => names.length >= 2);
  final votes = <double, double>{};
  final supporters = <double, Set<String>>{};
  for (final (name, v, w) in sources) {
    for (final (value, k) in agreed ? [(v, 1.0)] : variants(v)) {
      final key = value.roundToDouble();
      votes[key] = (votes[key] ?? 0) + w * k;
      (supporters[key] ??= {}).add(name);
    }
  }
  double? total;
  var confidence = 0.0;
  var checks = <String>[];
  if (votes.isNotEmpty) {
    total = votes.keys.reduce((a, b) {
      final c = votes[a]!.compareTo(votes[b]!);
      if (c != 0) return c > 0 ? a : b;
      return a % 500 == 0 ? a : b;
    });
    final weight = sources.fold<double>(0, (s, x) => s + x.$3);
    checks = supporters[total]!.toList()..sort();
    confidence = 0.35 + 0.5 * votes[total]! / weight + (checks.length >= 2 ? 0.1 : 0);
  } else {
    final all = [for (final l in lines) ...receiptAmounts(l)].where((v) => cash == null || v < cash).toList();
    if (all.isNotEmpty) {
      total = all.reduce(math.max);
      confidence = 0.25;
      checks = ['số lớn nhất trên hóa đơn'];
    }
  }
  var date = _parseDate(lines);
  final time = date != null && date.hour == 0 && date.minute == 0 ? _timeOf(lines) : null;
  if (date != null && time != null) date = DateTime(date.year, date.month, date.day, time.$1, time.$2);
  if (date != null) confidence += 0.03;
  if (merchant != null) confidence += 0.02;
  // chỉ một chỗ trên hóa đơn cho ra số này, không có gì đối chiếu thì để người dùng xem lại
  // tổng tiền hàng và các dòng hàng là số trước giảm giá, chưa thấy số thực trả thì cũng chưa chắc
  final paid = checks.contains('dòng TỔNG') || checks.contains('tiền khách đưa − tiền thừa');
  if (checks.length < 2 || !paid) confidence = math.min(confidence, 0.75);
  return ParsedReceipt(
      kind: kind,
      merchant: merchant,
      address: _address(lines, merchant),
      vat: vat,
      vatRate: vatRate,
      receiptType: receiptType(lines, merchant, kind),
      total: total,
      date: date,
      items: items,
      confidence: math.min(1, (confidence * 100).roundToDouble() / 100),
      checks: checks);
}
