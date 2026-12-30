/// يحسب تعبيراً حسابياً بسيطاً مثل `5×150` أو `(2+3)*10`.
/// يعيد null إذا كان التعبير غير صالح أو يؤدي إلى قسمة على صفر.
double? evaluateArithmeticExpression(String input) {
  final source = input
      .replaceAll(' ', '')
      .replaceAll(',', '')
      .replaceAll('×', '*')
      .replaceAll('x', '*')
      .replaceAll('X', '*')
      .replaceAll('÷', '/');
  if (source.isEmpty) return null;
  final value = _ArithmeticParser(source).parse();
  return value != null && value.isFinite ? value : null;
}

class _ArithmeticParser {
  _ArithmeticParser(this._text);

  final String _text;
  int _pos = 0;

  double? parse() {
    final value = _expression();
    return value != null && _pos == _text.length ? value : null;
  }

  double? _expression() {
    final first = _term();
    if (first == null) return null;
    var value = first;
    while (_pos < _text.length && (_text[_pos] == '+' || _text[_pos] == '-')) {
      final operator = _text[_pos++];
      final right = _term();
      if (right == null) return null;
      value = operator == '+' ? value + right : value - right;
    }
    return value;
  }

  double? _term() {
    final first = _factor();
    if (first == null) return null;
    var value = first;
    while (_pos < _text.length && (_text[_pos] == '*' || _text[_pos] == '/')) {
      final operator = _text[_pos++];
      final right = _factor();
      if (right == null) return null;
      if (operator == '/') {
        if (right == 0) return null;
        value = value / right;
      } else {
        value = value * right;
      }
    }
    return value;
  }

  double? _factor() {
    if (_pos >= _text.length) return null;
    final char = _text[_pos];
    if (char == '-' || char == '+') {
      _pos++;
      final value = _factor();
      if (value == null) return null;
      return char == '-' ? -value : value;
    }
    if (char == '(') {
      _pos++;
      final value = _expression();
      if (value == null || _pos >= _text.length || _text[_pos] != ')') {
        return null;
      }
      _pos++;
      return value;
    }
    return _number();
  }

  double? _number() {
    final match = RegExp(r'\d+(\.\d+)?|\.\d+').matchAsPrefix(_text, _pos);
    if (match == null) return null;
    _pos = match.end;
    return double.tryParse(match.group(0)!);
  }
}
