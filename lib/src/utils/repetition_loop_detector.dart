/// Where a reply fell into a loop, and what is worth keeping of it.
class RepetitionLoop {
  const RepetitionLoop({
    required this.start,
    required this.unit,
    required this.repeats,
    required this.keepLength,
  });

  /// Where the repeating stretch begins in the text that was checked.
  final int start;

  /// The piece that repeats, with its whitespace as first written.
  final String unit;

  /// How many whole copies of [unit] the stretch held when it was found.
  final int repeats;

  /// How much of the checked text to keep: everything before the loop and
  /// one copy of [unit], cut back to the last finished sentence when one
  /// ends close by.
  final int keepLength;

  /// The checked [text] without the loop.
  String keep(String text) => text.substring(0, keepLength);
}

/// Notices when a streamed reply has fallen into a loop, repeating the same
/// letter, word, sentence or paragraph without end.
///
/// Some models, local ones most of all, get stuck this way, and nothing else
/// stops them until the output token limit, which can be minutes of the same
/// line at the reader's cost. The detector looks only at the end of the text:
/// a loop is a stretch at the very end that is one piece repeated, compared
/// with runs of whitespace taken as one space so a loop that varies its line
/// breaks still counts.
///
/// Ordinary writing repeats too ("Nooooo", "ha ha ha", a refrain), so a
/// stretch counts only once it is at least [minSpan] characters long and
/// holds at least [minRepeats] copies of its piece. Pieces longer than
/// [maxUnit] characters are not looked for. A loop whose copies differ by a
/// word is not caught.
///
/// Feed it the whole text so far with [check] as it grows; it does the work
/// only every [checkEvery] new characters.
class RepetitionLoopDetector {
  RepetitionLoopDetector({
    this.minSpan = 300,
    this.minRepeats = 4,
    this.maxUnit = 800,
    this.checkEvery = 200,
  }) : assert(minRepeats >= 2),
       assert(maxUnit >= 1);

  final int minSpan;
  final int minRepeats;
  final int maxUnit;
  final int checkEvery;

  int _checkedAt = 0;

  /// Looks for a loop at the end of [text] once it has grown by
  /// [checkEvery] characters since the last look, and returns it if found.
  RepetitionLoop? check(String text) {
    if (text.length < _checkedAt) _checkedAt = 0;
    if (text.length - _checkedAt < checkEvery) return null;
    _checkedAt = text.length;
    return find(text);
  }

  /// Forgets how far the text was checked, for a reply that starts over.
  void reset() => _checkedAt = 0;

  /// Looks for a loop at the end of [text] now.
  RepetitionLoop? find(String text) {
    // A loop found as early as [check] finds it fits in this window; a
    // larger jump of text (a turn that arrived whole) is looked at again in
    // full when its loop reaches the window's start.
    final window = maxUnit * minRepeats + minSpan + checkEvery * 4;
    final from = text.length > window ? text.length - window : 0;
    final found = _findFrom(text, from);
    if (found == null || from == 0 || found.start > from) return found;
    return _findFrom(text, 0);
  }

  RepetitionLoop? _findFrom(String text, int from) {
    final normal = StringBuffer();
    final origin = <int>[];
    var inSpace = false;
    for (var i = from; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      final space =
          code == 0x20 ||
          code == 0x09 ||
          code == 0x0A ||
          code == 0x0D ||
          code == 0xA0;
      if (space) {
        if (inSpace) continue;
        inSpace = true;
        normal.writeCharCode(0x20);
      } else {
        inSpace = false;
        normal.writeCharCode(code);
      }
      origin.add(i);
    }
    final n = normal.toString();
    // Trailing whitespace is left out so a loop is judged by its last piece
    // of text, not by where the stream happened to break. A copy that ends
    // in that whitespace still counts as whole, so one character of slack is
    // allowed in the count of copies.
    var length = n.length;
    if (length > 0 && n.codeUnitAt(length - 1) == 0x20) length--;
    final fits = (length + 1) ~/ minRepeats;
    final longest = maxUnit < fits ? maxUnit : fits;
    for (var unit = 1; unit <= longest; unit++) {
      var matched = 0;
      for (var i = length - 1; i - unit >= 0; i--) {
        if (n.codeUnitAt(i) != n.codeUnitAt(i - unit)) break;
        matched++;
      }
      final span = matched + unit;
      if (span < minSpan || span + 1 < unit * minRepeats) continue;
      final begin = length - span;
      final start = origin[begin];
      final unitEnd = origin[begin + unit - 1] + 1;
      return RepetitionLoop(
        start: start,
        unit: text.substring(start, unitEnd),
        repeats: (span + 1) ~/ unit,
        keepLength: _sentenceEnd(text, unitEnd, unitEnd - start),
      );
    }
    return null;
  }

  /// Where to stop the kept text: the end of the first sentence that
  /// finishes within one more [unit] characters of [end] (the stretch can
  /// begin partway into a sentence, so its first copy may stop short of the
  /// sentence end), or else the last sentence or line that finished within
  /// a few hundred characters before it, so the reply doesn't stop mid word.
  /// Failing both, [end] with trailing whitespace dropped.
  static int _sentenceEnd(String text, int end, int unit) {
    final trimmed = _trimRight(text, end);
    final ahead = trimmed + unit < text.length ? trimmed + unit : text.length;
    for (var i = trimmed; i <= ahead; i++) {
      final after = _sentenceEndAt(text, i, ahead);
      if (after != null) return after;
    }
    const reach = 400;
    final limit = trimmed > reach ? trimmed - reach : 0;
    for (var i = trimmed; i > limit; i--) {
      if (text[i - 1] == '\n' && i - 1 > limit) {
        return _trimRight(text, i - 1);
      }
      final after = _sentenceEndAt(text, i, trimmed);
      if (after != null) return after;
    }
    return trimmed;
  }

  /// When a sentence mark ends `text[0..i)`, where the sentence ends once
  /// any closing quotes or emphasis up to [limit] are taken along; null when
  /// it isn't the end of a sentence.
  static int? _sentenceEndAt(String text, int i, int limit) {
    if (i == 0 || !_isSentenceMark(text[i - 1])) return null;
    var after = i;
    while (after < limit && _isCloser(text[after])) {
      after++;
    }
    if (after == text.length || after == limit || _isSpace(text[after])) {
      return after;
    }
    return null;
  }

  static int _trimRight(String text, int end) {
    var i = end;
    while (i > 0 && _isSpace(text[i - 1])) {
      i--;
    }
    return i;
  }

  static bool _isSentenceMark(String c) =>
      c == '.' || c == '!' || c == '?' || c == '…';

  static bool _isCloser(String c) =>
      c == '"' ||
      c == "'" ||
      c == '”' ||
      c == '’' ||
      c == '»' ||
      c == ')' ||
      c == ']' ||
      c == '*' ||
      c == '_';

  static bool _isSpace(String c) =>
      c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ' ';
}
