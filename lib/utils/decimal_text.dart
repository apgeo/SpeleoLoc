/// Parses a number a person typed, taking a decimal comma for a decimal
/// point: a Romanian decimal keypad types `,`, and a pasted `45,359167` must
/// not be mistaken for garbage.
///
/// Returns `null` for empty or unparseable input. NaN and infinities are
/// rejected because `double.tryParse` accepts them.
double? parseDecimalText(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return null;
  final value = double.tryParse(trimmed.replaceAll(',', '.'));
  return value != null && value.isFinite ? value : null;
}
