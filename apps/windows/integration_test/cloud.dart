import 'dart:convert';
import 'dart:io';

/// The local Firebase emulators, spoken to directly (past the rules), to put
/// made-up data in and to see what the app really uploaded.
class Cloud {
  Cloud._();

  static const host = '127.0.0.1';
  static const authPort = 9099;
  static const firestorePort = 8080;
  static const email = 'ali@mail.com';
  static const password = 'secret1';
  static const businessId = 'b1';

  static const _project = 'sprint14-d3ab2';
  static const _auth =
      'http://$host:$authPort/identitytoolkit.googleapis.com/v1';
  static const _documents =
      'http://$host:$firestorePort/v1/projects/$_project/databases/(default)/documents';

  static Future<Map<String, dynamic>> _send(
    String method,
    String url, [
    Object? body,
  ]) async {
    final client = HttpClient();
    try {
      final request = await client.openUrl(method, Uri.parse(url));
      request.headers
        ..set('authorization', 'Bearer owner')
        ..contentType = ContentType.json;
      if (body != null) request.write(jsonEncode(body));
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode >= 300) throw StateError('$url: $text');
      return jsonDecode(text) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }

  static Map<String, dynamic> _value(Object? v) => switch (v) {
    null => {'nullValue': null},
    final String s => {'stringValue': s},
    final bool b => {'booleanValue': b},
    final int i => {'integerValue': '$i'},
    final double d => {'doubleValue': d},
    final DateTime t => {'timestampValue': t.toUtc().toIso8601String()},
    final List<Object?> l => {
      'arrayValue': {'values': l.map(_value).toList()},
    },
    final Map<String, Object?> m => {
      'mapValue': {'fields': m.map((k, v) => MapEntry(k, _value(v)))},
    },
    _ => throw ArgumentError.value(v),
  };

  static Future<void> _put(String path, Map<String, Object?> data) => _send(
    'PATCH',
    '$_documents/$path',
    {'fields': data.map((k, v) => MapEntry(k, _value(v)))},
  );

  /// An owner with one business, one product, one sale and one expense.
  static Future<void> seed() async {
    final account = await _send('POST', '$_auth/accounts:signUp?key=demo', {
      'email': email,
      'password': password,
      'displayName': 'Ali',
    });
    final uid = account['localId'] as String;
    await _send('POST', '$_auth/projects/$_project/accounts:update', {
      'localId': uid,
      'emailVerified': true,
    });
    final now = DateTime.now();
    await _put('users/$uid', {
      'uid': uid,
      'name': 'Ali',
      'email': email,
      'password': '',
      'profilePic': null,
      'deviceTokens': ['phone'],
      'isEmailVerified': true,
      'createdAt': now,
    });
    await _put('businesses/$businessId', {
      'id': businessId,
      'name': 'Web test',
      'type': 'Shop',
      'currency': 'PKR',
      'createdAt': now,
      'ownerId': uid,
      'participantIds': <Object?>[],
      'settings': <String, Object?>{},
    });
    await _put('businesses/$businessId/products/p1', {
      'id': 'p1',
      'businessId': businessId,
      'title': 'Shirt',
      'isTheya': true,
      'classification': 'Fixed',
      'msrpPrice': 900,
      'unitType': 'Piece',
      'currentStock': 5,
    });
    await _put('businesses/$businessId/sales/old', {
      'id': 'old',
      'businessId': businessId,
      'productIds': ['p1'],
      'productTitles': ['Sale from the phone'],
      'soldAtPrice': 1500,
      'quantity': 1,
      'measurement': 1,
      'dateTime': now.subtract(const Duration(days: 1)),
      'items': <Object?>[],
      'recordedById': uid,
      'stockTracked': false,
    });
  }

  static Future<bool> acceptsPassword() async {
    try {
      await _send('POST', '$_auth/accounts:signInWithPassword?key=demo', {
        'email': email,
        'password': password,
      });
      return true;
    } on StateError {
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> _list(String path) async {
    final answer = await _send('GET', '$_documents/$path?pageSize=100');
    return [
      for (final d in (answer['documents'] as List<dynamic>? ?? const []))
        (d as Map<String, dynamic>)['fields'] as Map<String, dynamic>,
    ];
  }

  static Future<List<String>> sales() async => [
    for (final s in await _list('businesses/$businessId/sales'))
      ((s['productTitles'] as Map)['arrayValue']
              as Map)['values'][0]['stringValue']
          as String,
  ];

  static Future<List<String>> expenses() async => [
    for (final e in await _list('businesses/$businessId/expenses'))
      (e['category'] as Map)['stringValue'] as String,
  ];

  /// Push tokens on the profile: the PC must leave the phone's alone.
  static Future<List<String>> pushTokens() async => [
    for (final t
        in (((await _list('users')).single['deviceTokens'] as Map)['arrayValue']
                as Map)['values']
            as List)
      (t as Map)['stringValue'] as String,
  ];
}
