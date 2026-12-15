import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:googleapis/sheets/v4.dart' show DetailedApiRequestError;
import 'package:http/http.dart' as http;

enum FailureKind {
  /// A read failed: the last known value is still used.
  readKeptLastValue,

  /// A change the user made wasn't confirmed by Google: nothing was saved,
  /// neither in the Sheet nor on the phone.
  notSaved,

  /// An automatic write failed; it's redone on the next launch/refresh.
  background,
}

/// One failed network call, reported to the UI as a line of the red error
/// banner: which value is affected, and a short reason.
class ApiFailure {
  /// The value concerned, e.g. "Cours de BNP Europe 600".
  final String value;
  final String reason;

  final FailureKind kind;

  const ApiFailure({
    required this.value,
    required this.reason,
    required this.kind,
  });

  factory ApiFailure.from(String value, Object error, FailureKind kind) =>
      ApiFailure(value: value, reason: describeError(error), kind: kind);
}

/// Short, human-readable reason for a network/API error.
String describeError(Object e) {
  if (e is SocketException || e is http.ClientException) {
    return 'pas de connexion';
  }
  if (e is TimeoutException) return 'délai dépassé';
  if (e is PlatformException &&
      (e.code == 'network_error' || '${e.message}'.contains('7:'))) {
    return 'pas de connexion';
  }
  if (e is DetailedApiRequestError) return 'Google a répondu ${e.status}';
  var text = e.toString().replaceFirst(RegExp(r'^\w*Exception: '), '');
  if (text.length > 120) text = '${text.substring(0, 117)}…';
  return text;
}
