double weightInKg(String formula, double input) {
  final value = _FormulaParser(formula, input).parse();
  if (!value.isFinite || value < 0 || value > 1000000000) {
    throw const FormatException('换算总重超出有效范围');
  }
  return value;
}

void validateFormula(String formula) {
  _FormulaParser(formula, null).parse();
}

class _FormulaParser {
  _FormulaParser(String formula, this.input)
    : source = formula.replaceAll(RegExp(r'\s+'), '');

  final String source;
  final double? input;
  var offset = 0;
  var depth = 0;

  double parse() {
    if (source.length > 200) throw const FormatException('公式最多 200 字');
    final value = expression();
    if (offset != source.length) throw const FormatException('公式含无效字符');
    return value;
  }

  bool take(String token) {
    if (!source.startsWith(token, offset)) return false;
    offset += token.length;
    return true;
  }

  double expression() {
    var value = product();
    while (true) {
      if (take('+')) {
        value += product();
      } else if (take('-')) {
        value -= product();
      } else {
        return value;
      }
    }
  }

  double product() {
    var value = factor();
    while (true) {
      if (take('*')) {
        value *= factor();
      } else if (take('/')) {
        final denominator = factor();
        if (denominator == 0) throw const FormatException('公式不能除以零');
        value /= denominator;
      } else {
        return value;
      }
    }
  }

  double factor() {
    if (take('+')) return factor();
    if (take('-')) return -factor();
    if (take('(')) {
      if (++depth > 30) throw const FormatException('公式括号嵌套过多');
      final value = expression();
      if (!take(')')) throw const FormatException('公式缺少右括号');
      depth--;
      return value;
    }
    if (take('填写重量')) return input ?? double.nan;
    final match = RegExp(
      r'(?:\d+(?:\.\d*)?|\.\d+)',
    ).matchAsPrefix(source, offset);
    if (match == null) throw const FormatException('公式只能使用填写重量、数字和四则运算');
    offset = match.end;
    return double.parse(match[0]!);
  }
}
