/// "How was this calculated?" support. Every number the app shows is wrapped
/// in an [Explained] that lists its inputs, assumptions and steps. Labels are
/// keys; the app translates them (Arabic / English).
enum LineKind { input, assumption, constant, step, result }

class ExplainLine {
  final LineKind kind;
  final String key;
  final double? value;
  final String unit;

  /// Free text value for non-numeric inputs (e.g. "gel", "south").
  final String? text;

  /// True when this input came from an "I don't know" default.
  final bool estimated;

  const ExplainLine(this.kind, this.key,
      {this.value, this.unit = '', this.text, this.estimated = false});

  const ExplainLine.input(this.key,
      {this.value, this.unit = '', this.text, this.estimated = false})
      : kind = LineKind.input;
  const ExplainLine.assume(this.key,
      {this.value, this.unit = '', this.text, this.estimated = true})
      : kind = LineKind.assumption;
  const ExplainLine.constant(this.key, {this.value, this.unit = '', this.text})
      : kind = LineKind.constant,
        estimated = false;
  const ExplainLine.step(this.key, {this.value, this.unit = '', this.text})
      : kind = LineKind.step,
        estimated = false;
  const ExplainLine.result(this.key, {this.value, this.unit = '', this.text})
      : kind = LineKind.result,
        estimated = false;

  @override
  String toString() =>
      '${kind.name}:$key=${value ?? text ?? ''}$unit${estimated ? ' (est)' : ''}';
}

class Explained<T> {
  final T value;

  /// Key of a one-line formula (translated by the app).
  final String formulaKey;
  final List<ExplainLine> lines;

  const Explained(this.value, this.formulaKey, this.lines);

  bool get isEstimate => lines.any((l) => l.estimated);

  Explained<R> map<R>(R Function(T) f) => Explained(f(value), formulaKey, lines);
}
