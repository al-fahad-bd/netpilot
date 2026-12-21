import 'package:flutter/material.dart';

/// Day presets. The native rule stores a weekday bitmask (bit 0 = Sunday …
/// bit 6 = Saturday); masks that match no preset (e.g. set with
/// `hotspotctl schedule add --days mon,wed`) show as [custom].
enum ScheduleDays {
  everyDay('Every day', 0x7f),
  weekdays('Weekdays', 0x3e),
  weekends('Weekends', 0x41),
  custom('Custom', 0);

  final String label;
  final int mask;
  const ScheduleDays(this.label, this.mask);

  static const presets = [everyDay, weekdays, weekends];

  static ScheduleDays fromMask(int mask) =>
      presets.firstWhere((d) => d.mask == mask, orElse: () => custom);
}

enum ScheduleAction {
  limit('Limit'),
  block('Block');

  final String label;
  const ScheduleAction(this.label);
}

class ScheduleModel {
  final String id;
  final String deviceId;
  final ScheduleDays days;

  /// Only used when [days] is [ScheduleDays.custom].
  final int customDaysMask;
  final TimeOfDay start;

  /// Exclusive. An end at or before [start] runs past midnight; equal = all day.
  final TimeOfDay end;
  final ScheduleAction action;

  /// Replaces the device's own limit while active. 0 = unlimited.
  final int downloadLimitBps;
  final int uploadLimitBps;
  final bool enabled;

  /// Reported by the backend: the rule is in effect right now.
  final bool active;

  const ScheduleModel({
    required this.id,
    required this.deviceId,
    required this.days,
    required this.start,
    required this.end,
    this.customDaysMask = 0,
    this.action = ScheduleAction.limit,
    this.downloadLimitBps = 0,
    this.uploadLimitBps = 0,
    this.enabled = true,
    this.active = false,
  });

  int get daysMask => days == ScheduleDays.custom ? customDaysMask : days.mask;

  static const _dayNames = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  String get daysLabel => days != ScheduleDays.custom
      ? days.label
      : [
          for (var i = 0; i < 7; i++)
            if (daysMask & (1 << i) != 0) _dayNames[i],
        ].join(', ');

  ScheduleModel copyWith({bool? enabled, bool? active}) => ScheduleModel(
    id: id,
    deviceId: deviceId,
    days: days,
    customDaysMask: customDaysMask,
    start: start,
    end: end,
    action: action,
    downloadLimitBps: downloadLimitBps,
    uploadLimitBps: uploadLimitBps,
    enabled: enabled ?? this.enabled,
    active: active ?? this.active,
  );

  static int _minutes(TimeOfDay t) => t.hour * 60 + t.minute;
  static TimeOfDay _time(int m) =>
      TimeOfDay(hour: (m ~/ 60) % 24, minute: m % 60);

  /// Native protocol v3 schedule object (docs/protocol.md).
  Map<String, Object?> toJson() => {
    'id': id,
    'deviceId': deviceId,
    'days': daysMask,
    'startMinute': _minutes(start),
    'endMinute': _minutes(end),
    'action': action.name,
    'downloadBps': action == ScheduleAction.limit ? downloadLimitBps : 0,
    'uploadBps': action == ScheduleAction.limit ? uploadLimitBps : 0,
    'enabled': enabled,
  };

  factory ScheduleModel.fromJson(Map<String, Object?> j) {
    final mask = j['days'] as int? ?? ScheduleDays.everyDay.mask;
    return ScheduleModel(
      id: j['id'] as String,
      deviceId: j['deviceId'] as String,
      days: ScheduleDays.fromMask(mask),
      customDaysMask: mask,
      start: _time(j['startMinute'] as int? ?? 0),
      end: _time(j['endMinute'] as int? ?? 0),
      action: j['action'] == 'block'
          ? ScheduleAction.block
          : ScheduleAction.limit,
      downloadLimitBps: j['downloadBps'] as int? ?? 0,
      uploadLimitBps: j['uploadBps'] as int? ?? 0,
      enabled: j['enabled'] != false,
      active: j['active'] == true,
    );
  }
}
