import 'dart:convert';
import 'dart:io';

/// The local Firebase emulators, spoken to directly (past the rules), to put
/// made-up data in and to see what the app really uploaded.
class Cloud {
  Cloud._();

  static const host = '127.0.0.1';
  static const authPort = 9099;
  static const firestorePort = 8080;
  static const storagePort = 9199;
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

  /// The whole document, or with [onlyThese] just the fields in [data].
  static Future<void> _put(
    String path,
    Map<String, Object?> data, {
    bool onlyThese = false,
  }) => _send(
    'PATCH',
    '$_documents/$path'
        '${onlyThese ? '?${data.keys.map((k) => 'updateMask.fieldPaths=$k').join('&')}' : ''}',
    {'fields': data.map((k, v) => MapEntry(k, _value(v)))},
  );

  /// Someone with a verified email, and their profile. Returns their uid.
  static Future<String> _person(String name, String email) async {
    final account = await _send('POST', '$_auth/accounts:signUp?key=demo', {
      'email': email,
      'password': password,
      'displayName': name,
    });
    final uid = account['localId'] as String;
    await _send('POST', '$_auth/projects/$_project/accounts:update', {
      'localId': uid,
      'emailVerified': true,
    });
    await _put('users/$uid', {
      'uid': uid,
      'name': name,
      'email': email,
      'password': '',
      'profilePic': null,
      'deviceTokens': ['phone'],
      'isEmailVerified': true,
      'createdAt': DateTime.now(),
    });
    return uid;
  }

  /// What opening the link in the verification email does.
  static Future<void> verifyEmail(String email) async {
    final found = await _send(
      'POST',
      '$_auth/projects/$_project/accounts:lookup',
      {
        'email': [email],
      },
    );
    final account = (found['users'] as List).single as Map<String, dynamic>;
    await _send('POST', '$_auth/projects/$_project/accounts:update', {
      'localId': account['localId'],
      'emailVerified': true,
    });
  }

  /// The name in someone's profile; null without one.
  static Future<String?> profileName(String uid) async {
    try {
      final doc = await _send('GET', '$_documents/users/$uid');
      final fields = doc['fields'] as Map<String, dynamic>;
      return (fields['name'] as Map<String, dynamic>)['stringValue'] as String?;
    } on StateError {
      return null;
    }
  }

  /// An owner with one business, one product, one sale and one expense.
  /// Returns the owner's uid.
  static Future<String> seed() async {
    final uid = await _person('Ali', email);
    final now = DateTime.now();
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
      'dateTime': now, // the pages open on today
      'items': <Object?>[],
      'recordedById': uid,
      'stockTracked': false,
    });
    return uid;
  }

  static Future<List<Map<String, dynamic>>> _list(String path) async {
    final answer = await _send('GET', '$_documents/$path?pageSize=300');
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

  /// Push tokens on the owner's profile: the PC must leave the phone's alone.
  static Future<List<String>> pushTokens() async {
    final owner = (await _list(
      'users',
    )).singleWhere((u) => (u['email'] as Map)['stringValue'] == email);
    final tokens = (owner['deviceTokens'] as Map)['arrayValue'] as Map;
    return [
      for (final t in tokens['values'] as List)
        (t as Map)['stringValue'] as String,
    ];
  }
}

/// A chat between the owner and Sara, who is on her phone. Also does what the
/// server's functions do when a message lands (functions/src/chat.js), which
/// don't run here.
class ChatCloud {
  final String owner;
  final String sara;
  final _counted = <String>{};
  ChatCloud._(this.owner, this.sara);

  late final String chatId = ([owner, sara]..sort()).join('_');
  String get _chat => 'chats/$chatId';

  static Future<ChatCloud> seed(String owner) async {
    final sara = await Cloud._person('Sara', 'sara@mail.com');
    final chat = ChatCloud._(owner, sara);
    final now = DateTime.now();
    await Cloud._put('participants/${Cloud.businessId}_$sara', {
      'id': '${Cloud.businessId}_$sara',
      'businessId': Cloud.businessId,
      'userId': sara,
      'role': 'salesman',
      'isActive': true,
      'status': 'active',
      'invitedBy': owner,
      'assignedAt': now,
    });
    await Cloud._put('businesses/${Cloud.businessId}', {
      'participantIds': [sara],
    }, onlyThese: true);
    await Cloud._put(chat._chat, {
      'members': [owner, sara]..sort(),
      'businessId': Cloud.businessId,
      'createdBy': sara,
      'createdAt': now,
      'retentionDays': 0,
    });
    return chat;
  }

  Future<void> saraSays(String id, String text) async {
    final now = DateTime.now();
    await Cloud._put('$_chat/messages/$id', {
      'id': id,
      'senderId': sara,
      'type': 'text',
      'text': text,
      'createdAt': now,
      'updatedAt': now,
      'sentAt': now,
      'expireAt': now.add(const Duration(days: 30)),
    });
    await _count(id, sara, text, now, unread: 1);
  }

  /// Who has blocked the other.
  Future<List<String>> blockedBy() async {
    for (final chat in await Cloud._list('chats')) {
      final by = (chat['blockedBy'] as Map?)?['arrayValue'] as Map?;
      return [
        for (final v in by?['values'] as List? ?? const [])
          (v as Map)['stringValue'] as String,
      ];
    }
    return const [];
  }

  Future<void> saraBlocks({required bool block}) => Cloud._put(_chat, {
    'blockedBy': [if (block) sara],
  }, onlyThese: true);

  Future<void> _count(
    String id,
    String sender,
    String text,
    DateTime at, {
    int unread = 0,
  }) async {
    _counted.add(id);
    await Cloud._put(_chat, {
      'lastMessage': {
        'id': id,
        'type': 'text',
        'text': text,
        'senderId': sender,
        'deleted': false,
        'at': at,
      },
      'lastMessageAt': at,
      'changedAt': at,
      'messageCount': _counted.length,
      if (unread > 0) 'unread': {owner: unread},
    }, onlyThese: true);
  }

  /// What the owner has sent, by kind: the text, or the file's fields.
  Future<Map<String, Map<String, dynamic>>> fromOwner() async {
    final sent = <String, Map<String, dynamic>>{};
    for (final m in await Cloud._list('$_chat/messages')) {
      if ((m['senderId'] as Map)['stringValue'] != owner) continue;
      final type = (m['type'] as Map)['stringValue'] as String;
      sent[type] = m;
      final id = (m['id'] as Map)['stringValue'] as String;
      if (!_counted.contains(id)) {
        final at = (m['createdAt'] as Map)['timestampValue'] as String;
        await _count(id, owner, type, DateTime.parse(at));
      }
    }
    return sent;
  }
}

/// The plain values of a map field, as the app writes them.
Map<String, dynamic> fields(Object? map) => {
  for (final MapEntry(:key, :value)
      in (((map! as Map)['mapValue'] as Map)['fields'] as Map).entries)
    key as String: switch (value as Map) {
      {'integerValue': final String i} => int.parse(i),
      {'arrayValue': final Map<dynamic, dynamic> a} => [
        for (final v in a['values'] as List? ?? const [])
          int.parse((v as Map)['integerValue'] as String),
      ],
      final v => v.values.single,
    },
};
