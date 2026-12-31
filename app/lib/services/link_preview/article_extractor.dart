/// Pure, dependency-free article-body extraction for fetched HTML.
///
/// The extractor works on a raw HTML string (no DOM package, no network, no
/// script execution) and returns the **inner HTML** of the best candidate
/// container. The caller ([LinkMetadata]) keeps its existing entity
/// decoding, block-tag stripping, whitespace collapse and length cap, so
/// this module only decides *which region* holds the article.
///
/// Selection order:
/// 1. Explicit site-adapter selectors ([preferredSelectors]), tried in order.
///    A selector that matches an empty shell is skipped so a login wall or
///    a placeholder node does not win over a real body elsewhere.
/// 2. Text-density scoring over block containers (a small Readability-style
///    heuristic): visible length, paragraph count, link density and
///    punctuation. Outer wrappers are descended into when a direct child
///    carries most of the text, so a whole-page `<body>` does not beat the
///    actual article column.
/// 3. The caller's structural landmark fallback (`<article>`/`<main>`/
///    `<body>`) when nothing is dense enough.
///
/// Returns null when no container carries enough visible text; the caller
/// then stays metadata-only instead of persisting a navigation/error shell.
library;

/// Lightweight CSS-like selector supported by [ArticleExtractor].
///
/// Covers the subset declared by `site_adapters.dart`: comma groups,
/// descendant combinators (whitespace), tag names, `#id`, `.class`,
/// `[attr]` and `[attr="value"]`. Pseudo-classes (`:not(...)`, `:first-child`)
/// are intentionally not supported: a selector that cannot be parsed simply
/// matches nothing and the next strategy applies.
class _Selector {
  const _Selector(this.compounds);

  /// Compounds from left (outermost) to right (target).
  final List<_Compound> compounds;

  static _Selector? parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    // Split on descendant whitespace while keeping attribute values intact.
    final compounds = <_Compound>[];
    var buffer = '';
    var inAttr = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == '[') inAttr = true;
      if (ch == ']') inAttr = false;
      if (ch == ' ' && !inAttr) {
        final compound = _Compound.parse(buffer);
        if (compound == null) return null;
        compounds.add(compound);
        buffer = '';
      } else {
        buffer += ch;
      }
    }
    final last = _Compound.parse(buffer);
    if (last == null) return null;
    compounds.add(last);
    if (compounds.isEmpty) return null;
    return _Selector(compounds);
  }
}

class _Compound {
  const _Compound({
    this.tag,
    this.ids = const [],
    this.classes = const [],
    this.attrs = const [],
  });

  final String? tag;
  final List<String> ids;
  final List<String> classes;
  final List<_AttrConstraint> attrs;

  static _Compound? parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    String? tag;
    final ids = <String>[];
    final classes = <String>[];
    final attrs = <_AttrConstraint>[];

    var i = 0;
    // Leading tag name.
    final tagMatch = RegExp(r'^[a-zA-Z0-9]+').firstMatch(text);
    if (tagMatch != null) {
      tag = tagMatch.group(0)!.toLowerCase();
      i = tagMatch.end;
    }
    while (i < text.length) {
      final ch = text[i];
      if (ch == '#') {
        final m = RegExp(r'^#([\w-]+)').matchAsPrefix(text, i);
        if (m == null) return null;
        ids.add(m.group(1)!);
        i = m.end;
      } else if (ch == '.') {
        final m = RegExp(r'^\.([\w-]+)').matchAsPrefix(text, i);
        if (m == null) return null;
        classes.add(m.group(1)!);
        i = m.end;
      } else if (ch == '[') {
        final close = text.indexOf(']', i);
        if (close < 0) return null;
        final inner = text.substring(i + 1, close);
        final eq = inner.indexOf('=');
        String name;
        String? value;
        if (eq < 0) {
          name = inner.trim().toLowerCase();
        } else {
          name = inner.substring(0, eq).trim().toLowerCase();
          value = inner.substring(eq + 1).trim();
          if (value.length >= 2) {
            final first = value[0];
            final last = value[value.length - 1];
            if ((first == '"' && last == '"') ||
                (first == "'" && last == "'")) {
              value = value.substring(1, value.length - 1);
            }
          }
        }
        if (name.isEmpty) return null;
        attrs.add(_AttrConstraint(name, value));
        i = close + 1;
      } else {
        // Unknown selector token (pseudo-class etc.): unsupported.
        return null;
      }
    }
    return _Compound(tag: tag, ids: ids, classes: classes, attrs: attrs);
  }

  bool matches(_Element el) {
    if (tag != null && el.tag != tag) return false;
    for (final id in ids) {
      if (el.attrs['id'] != id) return false;
    }
    if (classes.isNotEmpty) {
      final elClasses = (el.attrs['class'] ?? '')
          .split(RegExp(r'\s+'))
          .where((c) => c.isNotEmpty)
          .toSet();
      for (final c in classes) {
        if (!elClasses.contains(c)) return false;
      }
    }
    for (final a in attrs) {
      final actual = el.attrs[a.name];
      if (actual == null) return false;
      if (a.value != null && actual.toLowerCase() != a.value!.toLowerCase()) {
        return false;
      }
    }
    return true;
  }
}

class _AttrConstraint {
  const _AttrConstraint(this.name, this.value);
  final String name;
  final String? value;
}

/// A parsed element with source offsets and bottom-up text metrics.
class _Element {
  _Element({
    required this.tag,
    required this.attrs,
    required this.openStart,
    required this.openEnd,
    required this.depth,
  });

  final String tag;
  final Map<String, String> attrs;
  final int openStart;
  final int openEnd;
  final int depth;
  int? closeStart;
  int? closeEnd;
  final List<_Element> children = [];
  _Element? parent;

  int visible = 0;
  int linkText = 0;
  int paragraphs = 0;
  int punctuation = 0;
}

class _Document {
  _Document(this.html, this.root, this.all);
  final String html;
  final _Element? root;
  final List<_Element> all;
}

class ArticleExtractor {
  const ArticleExtractor({
    this.minDenseTextLength = 120,
    this.maxTextLength = 20000,
  });

  /// Minimum visible characters for the density pass. Short articles still
  /// resolve through the explicit selector or structural landmark fallback.
  final int minDenseTextLength;
  final int maxTextLength;

  static const _voidTags = {
    'area',
    'base',
    'br',
    'col',
    'embed',
    'hr',
    'img',
    'input',
    'link',
    'meta',
    'param',
    'source',
    'track',
    'wbr',
  };

  /// Tags whose content is chrome, not article body. Mirrors the sanitizer in
  /// `LinkMetadata`; their subtrees never contribute to density metrics.
  static const _droppedTags = {
    'script',
    'style',
    'noscript',
    'svg',
    'template',
    'header',
    'footer',
    'nav',
    'aside',
    'form',
  };

  static const _blockTags = {
    'div',
    'section',
    'article',
    'main',
    'td',
    'li',
    'blockquote',
    'ul',
    'ol',
  };

  /// Containers the density descent is allowed to move into (never a single
  /// paragraph, so a sibling paragraph is not lost).
  static const _containerTags = {'div', 'section', 'article', 'main', 'td'};

  static final _tagToken = RegExp(
    r'<(/?)([a-zA-Z0-9]+)((?:[^>]*?))(/?)>',
    dotAll: true,
  );
  static final _comment = RegExp(r'<!--.*?-->', dotAll: true);
  // \x27 is a single quote inside this raw single-quoted literal.
  static final _attrPair = RegExp(
    r'([a-zA-Z_:][-a-zA-Z0-9_:]*)\s*=\s*'
    r'(?:"([^"]*)"|\x27([^\x27]*)\x27|([^\s>]+))',
  );
  static final _punct = RegExp(r'[，。！？；：、,.!?;:]');

  /// Extracts the best body region. [preferredSelectors] are tried first;
  /// returns null when no selector or dense container yields text.
  String? extract(String html, {List<String> preferredSelectors = const []}) {
    if (html.trim().isEmpty) return null;
    final doc = _parse(html);

    for (final rawSelector in preferredSelectors) {
      final selected = _selectFromDoc(doc, rawSelector);
      if (selected != null && selected.trim().isNotEmpty) return selected;
    }

    final dense = _densityNode(doc);
    final denseInner = _innerHtml(html, dense);
    if (denseInner != null && denseInner.trim().isNotEmpty) return denseInner;
    return null;
  }

  /// Raw inner HTML of the first non-empty match for [selector]. Comma
  /// groups are tried in declared order and, within a group, the longest
  /// visible match wins. Used for single-field adapters such as author and
  /// date. Returns null when the selector is empty/unsupported or no match
  /// contains visible text.
  String? extractBySelector(String html, String selector) {
    if (html.trim().isEmpty || selector.trim().isEmpty) return null;
    final doc = _parse(html);
    return _selectFromDoc(doc, selector);
  }

  String? _selectFromDoc(_Document doc, String selector) {
    for (final group in _splitSelectorGroups(selector)) {
      final parsed = _Selector.parse(group);
      if (parsed == null) continue;
      _Element? best;
      var bestLength = 0;
      for (final el in doc.all) {
        if (!_matches(el, parsed)) continue;
        if (el.visible <= 0) continue;
        if (el.visible > bestLength) {
          bestLength = el.visible;
          best = el;
        }
      }
      final inner = _innerHtml(doc.html, best);
      if (inner != null && inner.trim().isNotEmpty) return inner;
    }
    return null;
  }

  /// Density-only pass (exposed for focused tests).
  String? extractByDensity(String html) {
    if (html.trim().isEmpty) return null;
    final doc = _parse(html);
    return _innerHtml(html, _densityNode(doc));
  }

  _Element? _densityNode(_Document doc) {
    _Element? best;
    double bestScore = -1;
    for (final el in doc.all) {
      if (!_blockTags.contains(el.tag)) continue;
      if (_droppedTags.contains(el.tag)) continue;
      if (el.visible < minDenseTextLength) continue;
      final score = _score(el);
      if (score > bestScore) {
        bestScore = score;
        best = el;
      }
    }
    if (best == null) return null;

    // Descend through a single dominant content child so an outer wrapper
    // that also carries navigation/comment siblings does not win.
    var current = best;
    for (var guard = 0; guard < 32; guard++) {
      _Element? pick;
      var pickVisible = 0;
      final parentScore = _score(current);
      for (final child in current.children) {
        if (!_containerTags.contains(child.tag)) continue;
        if (child.visible <= 0) continue;
        if (child.visible < current.visible * 0.6) continue;
        if (_score(child) < parentScore * 0.85) continue;
        if (child.visible > pickVisible) {
          pickVisible = child.visible;
          pick = child;
        }
      }
      if (pick == null) break;
      current = pick;
    }
    return current;
  }

  double _score(_Element el) {
    if (el.visible <= 0) return 0;
    final linkRatio = (el.linkText / el.visible).clamp(0, 1);
    final score =
        el.visible * (1 - 0.85 * linkRatio) +
        el.paragraphs * 240 +
        el.punctuation * 4;
    return score.toDouble();
  }

  bool _matches(_Element el, _Selector selector) {
    final compounds = selector.compounds;
    var ci = compounds.length - 1;
    var node = el;
    if (!compounds[ci].matches(node)) return false;
    ci--;
    var ancestor = node.parent;
    while (ci >= 0) {
      while (ancestor != null && !compounds[ci].matches(ancestor)) {
        ancestor = ancestor.parent;
      }
      if (ancestor == null) return false;
      ci--;
      ancestor = ancestor.parent;
    }
    return true;
  }

  List<String> _splitSelectorGroups(String selector) {
    final groups = <String>[];
    var depth = 0;
    var start = 0;
    for (var i = 0; i < selector.length; i++) {
      final ch = selector[i];
      if (ch == '[') depth++;
      if (ch == ']') depth = (depth - 1).clamp(0, 1 << 31);
      if (ch == ',' && depth == 0) {
        groups.add(selector.substring(start, i));
        start = i + 1;
      }
    }
    groups.add(selector.substring(start));
    return groups.where((g) => g.trim().isNotEmpty).toList();
  }

  String? _innerHtml(String html, _Element? el) {
    if (el == null || el.closeStart == null) return null;
    final end = el.closeStart!;
    if (end <= el.openEnd) return null;
    if (end > html.length) return null;
    return html.substring(el.openEnd, end);
  }

  _Document _parse(String html) {
    final all = <_Element>[];
    final stack = <_Element>[];
    _Element? root;

    for (final match in _tagToken.allMatches(html)) {
      final isClose = match.group(1) == '/';
      final tag = (match.group(2) ?? '').toLowerCase();
      if (tag.isEmpty) continue;
      final selfClosing = (match.group(4) == '/') || _voidTags.contains(tag);

      if (isClose) {
        var idx = -1;
        for (var i = stack.length - 1; i >= 0; i--) {
          if (stack[i].tag == tag) {
            idx = i;
            break;
          }
        }
        if (idx < 0) continue;
        final el = stack[idx];
        el.closeStart = match.start;
        el.closeEnd = match.end;
        while (stack.length > idx) {
          _finalize(stack.removeLast(), html);
        }
      } else {
        final attrs = _parseAttrs(match.group(3) ?? '');
        final el = _Element(
          tag: tag,
          attrs: attrs,
          openStart: match.start,
          openEnd: match.end,
          depth: stack.length,
        );
        if (stack.isEmpty) {
          root = el;
        } else {
          el.parent = stack.last;
          stack.last.children.add(el);
        }
        all.add(el);
        if (!selfClosing) {
          stack.add(el);
        } else {
          el.closeStart = match.end;
          el.closeEnd = match.end;
          _finalize(el, html);
        }
      }
    }
    while (stack.isNotEmpty) {
      final el = stack.removeLast();
      el.closeStart ??= html.length;
      el.closeEnd ??= html.length;
      _finalize(el, html);
    }
    return _Document(html, root, all);
  }

  Map<String, String> _parseAttrs(String raw) {
    final attrs = <String, String>{};
    for (final m in _attrPair.allMatches(raw)) {
      final name = m.group(1)!.toLowerCase();
      final value = m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
      attrs[name] = value;
    }
    return attrs;
  }

  void _finalize(_Element el, String html) {
    if (_droppedTags.contains(el.tag)) {
      el.visible = 0;
      el.linkText = 0;
      el.paragraphs = 0;
      el.punctuation = 0;
      return;
    }

    var direct = 0;
    var punctuation = 0;
    var cursor = el.openEnd;
    for (final child in el.children) {
      if (child.openStart > cursor) {
        final gap = html.substring(cursor, child.openStart);
        final text = gap.replaceAll(_comment, '');
        direct += text.replaceAll(RegExp(r'\s+'), '').length;
        punctuation += _punct.allMatches(gap).length;
      }
      cursor = child.closeEnd ?? child.openEnd;
    }
    if (el.closeStart != null && el.closeStart! > cursor) {
      final gap = html.substring(cursor, el.closeStart!);
      final text = gap.replaceAll(_comment, '');
      direct += text.replaceAll(RegExp(r'\s+'), '').length;
      punctuation += _punct.allMatches(gap).length;
    }

    var visible = direct;
    var childLink = 0;
    var paragraphs = 0;
    for (final child in el.children) {
      visible += child.visible;
      childLink += child.linkText;
      paragraphs += child.paragraphs;
    }
    if ((el.tag == 'p' ||
            el.tag == 'li' ||
            el.tag == 'blockquote' ||
            RegExp(r'^h[1-6]$').hasMatch(el.tag)) &&
        visible > 0) {
      paragraphs += 1;
    }

    el.visible = visible;
    el.punctuation = punctuation;
    el.paragraphs = paragraphs;
    // An anchor's whole subtree is link text; otherwise sum descendants.
    el.linkText = el.tag == 'a' ? visible : childLink;
  }
}
