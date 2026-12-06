import 'dart:convert';

import 'package:flutter/services.dart';

/// Call after the host app initializes the native delivery SDK at launch.
abstract final class HightouchDelivery {
  static const _channel = MethodChannel('com.hightouch.flutter/delivery');
  static const _changes = EventChannel('com.hightouch.flutter/messageChanges');
  static const _push = EventChannel('com.hightouch.flutter/pushEvents');

  /// Follow native login, token re-association and user-switch semantics.
  static Future<void> identify(String userId, {Map<String, Object?>? traits}) {
    if (userId.trim().isEmpty) throw ArgumentError.value(userId, 'userId');
    return _channel.invokeMethod('identify', {
      'userId': userId,
      if (traits != null) 'traits': jsonEncode(traits),
    });
  }

  static Future<String?> get userId => _channel.invokeMethod<String>('userId');
  static Future<String> get anonymousId async =>
      (await _channel.invokeMethod<String>('anonymousId'))!;
  static Future<void> logout() => _channel.invokeMethod('logout');
  static Future<bool> get isDataCollectionEnabled async =>
      (await _channel.invokeMethod<bool>('collectionEnabled'))!;
  static Future<void> setDataCollectionEnabled(bool enabled) =>
      _channel.invokeMethod('setCollectionEnabled', enabled);
  static Future<void> wipeData() => _channel.invokeMethod('wipeData');

  /// For integrations receiving a token themselves. Use hex for APNs and the
  /// original case-sensitive string for FCM.
  static Future<void> registerToken(String token) =>
      _channel.invokeMethod('registerToken', token);

  /// iOS only. Request badge permission in the host app first.
  static Future<void> setBadge(int count) =>
      _channel.invokeMethod('setBadge', count);
  static Future<void> resetBadge() => setBadge(0);

  /// Silent payloads and custom actions forwarded by the native delegates.
  static final Stream<PushEvent> pushEvents =
      _push.receiveBroadcastStream().map(
            (event) => PushEvent._(Map<String, dynamic>.from(event as Map)),
          );

  /// Reload the current user's query when the native cache changes.
  static final Stream<MessageChange> messageChanges =
      _changes.receiveBroadcastStream().map((value) {
    final change = value as Map;
    return MessageChange(
      List<String>.from(change['insertedIds'] as List),
      List<String>.from(change['updatedIds'] as List),
      List<String>.from(change['removedIds'] as List),
    );
  });

  static Future<bool> get messagesEnabled async =>
      (await _channel.invokeMethod<bool>('messagesEnabled'))!;

  /// Returns the number of changed cache entries, or zero for unchanged or
  /// skipped syncs. Transport and decoding failures throw a PlatformException.
  static Future<int> syncMessages({bool force = false}) async =>
      (await _channel.invokeMethod<int>('sync', force))!;

  static Future<List<HightouchMessage>> messages({
    MessageQuery query = const MessageQuery(),
  }) async {
    final values =
        await _channel.invokeListMethod<Map>('messages', query._arguments);
    return values!.map(HightouchMessage._decode).toList(growable: false);
  }

  static Future<int> messageCount(
          {MessageQuery query = const MessageQuery()}) async =>
      (await _channel.invokeMethod<int>('messageCount', query._arguments))!;

  static Future<HightouchMessage?> message(String messageId) async {
    final value = await _channel.invokeMethod<Map>('message', messageId);
    return value == null ? null : HightouchMessage._decode(value);
  }

  static Future<bool> deleteMessage(String messageId) async =>
      (await _channel.invokeMethod<bool>('deleteMessage', messageId))!;
  static Future<int> clearCachedMessages() async =>
      (await _channel.invokeMethod<int>('clearMessages'))!;
  static Future<void> trackImpression(String messageId) =>
      _channel.invokeMethod('trackImpression', messageId);
  static Future<void> trackClick(String messageId, {String? identifier}) =>
      _channel.invokeMethod(
          'trackClick', {'messageId': messageId, 'identifier': identifier});
  static Future<void> trackDismissed(String messageId) =>
      _channel.invokeMethod('trackDismissed', messageId);
}

enum MessageSort {
  priorityThenNewest,
  priorityThenOldest,
  newestFirst,
  oldestFirst
}

class MessageQuery {
  const MessageQuery(
      {this.locationId,
      this.variantSlug,
      this.limit,
      this.includeExpired = false,
      this.sort = MessageSort.priorityThenNewest,
      this.now});
  final String? locationId;
  final String? variantSlug;
  final int? limit;
  final bool includeExpired;
  final MessageSort sort;
  final DateTime? now;

  Map<String, Object?> get _arguments => {
        'locationId': locationId,
        'variantSlug': variantSlug,
        'limit': limit,
        'includeExpired': includeExpired,
        'sort': sort.name,
        'now': now?.millisecondsSinceEpoch,
      };
}

class HightouchMessage {
  HightouchMessage._decode(Map fields)
      : raw = jsonDecode(fields['payload'] as String) as Map<String, dynamic>,
        createdAt = _date(fields['createdAt'] as num?),
        expiresAt = _date(fields['expiresAt'] as num?);

  /// Includes the original nested content, custom values and future fields.
  final Map<String, dynamic> raw;
  String get messageId => raw['messageId'] as String;
  String? _string(String key) => raw[key] is String ? raw[key] as String : null;
  String? get locationId => _string('locationId');
  String? get variantSlug => _string('variantSlug');
  String? get messageType => _string('messageType');
  String? get campaignId => _string('campaignId');
  String? get triggerType => _string('triggerType');
  String? get version => _string('version');
  String get priority =>
      const ['high', 'medium', 'low'].contains(raw['priority'])
          ? raw['priority'] as String
          : 'default';
  Object? get content => raw['content'];
  Object? get customValues => raw['customValues'];
  final DateTime? createdAt;
  final DateTime? expiresAt;
  static DateTime? _date(num? millis) {
    const maxMillis = 8640000000000000;
    if (millis == null ||
        !millis.isFinite ||
        millis < -maxMillis ||
        millis > maxMillis) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(millis.round(), isUtc: true);
  }
}

class MessageChange {
  const MessageChange(this.insertedIds, this.updatedIds, this.removedIds);
  final List<String> insertedIds;
  final List<String> updatedIds;
  final List<String> removedIds;
}

enum PushEventKind { customAction, silent, tap }

class PushEvent {
  PushEvent._(Map<String, dynamic> event)
      : kind = PushEventKind.values.byName(event['kind'] as String),
        actionType = event['actionType'] as String?,
        actionData = event['actionData'] as String?,
        buttonIdentifier = event['buttonIdentifier'] as String?,
        customData =
            Map<String, String>.from(event['customData'] as Map? ?? {});
  final PushEventKind kind;
  final String? actionType;
  final String? actionData;
  final String? buttonIdentifier;
  final Map<String, String> customData;
}
