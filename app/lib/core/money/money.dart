import 'package:decimal/decimal.dart';

/// Money is a Decimal parsed from the API's string amounts ("20000.00"). Never a double —
/// not even for display (formatting is done on the exact string).
extension type const Money(Decimal value) {
  static Money parse(String? s) => Money(Decimal.parse((s == null || s.isEmpty) ? '0' : s));
  static Money get zero => Money(Decimal.zero);

  Money operator +(Money o) => Money(value + o.value);
  Money operator -(Money o) => Money(value - o.value);
  bool get isNegative => value < Decimal.zero;

  /// "20,000.00 ETB" / "20,000.00 ብር"
  String format({String locale = 'en'}) {
    final parts = value.abs().toStringAsFixed(2).split('.');
    final digits = parts[0];
    final grouped = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(',');
      grouped.write(digits[i]);
    }
    return '${isNegative ? '-' : ''}$grouped.${parts[1]} ${locale == 'am' ? 'ብር' : 'ETB'}';
  }

  /// Exact string for sending back to the API.
  String toApi() => value.toStringAsFixed(2);
}
