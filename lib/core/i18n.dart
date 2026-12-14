import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

/// Motore i18n: bundle JSON piatti in `assets/locales/<lang>.json`,
/// fallback sull'italiano, interpolazione {x}.
class I18n extends ChangeNotifier {
  I18n._();
  static final I18n instance = I18n._();

  static const supported = ['it', 'en', 'de', 'es', 'fr'];
  static const names = {
    'it': 'Italiano',
    'en': 'English',
    'de': 'Deutsch',
    'es': 'Español',
    'fr': 'Français',
  };

  Map<String, String> _strings = {};
  Map<String, String> _fallback = {};
  String _lang = 'it';

  String get lang => _lang;

  Future<void> load(String lang) async {
    if (!supported.contains(lang)) lang = 'it';
    _fallback = await _read('it');
    _strings = lang == 'it' ? _fallback : await _read(lang);
    _lang = lang;
    notifyListeners();
  }

  Future<Map<String, String>> _read(String lang) async {
    final raw = await rootBundle.loadString('assets/locales/$lang.json');
    return (jsonDecode(raw) as Map<String, dynamic>)
        .map((k, v) => MapEntry(k, v.toString()));
  }

  String t(String key, [Map<String, Object?>? args]) {
    var s = _strings[key] ?? _fallback[key] ?? key;
    args?.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
    return s;
  }
}

/// Scorciatoia globale: t('nav.home'), t('library.items', {'n': 42})
String t(String key, [Map<String, Object?>? args]) => I18n.instance.t(key, args);
