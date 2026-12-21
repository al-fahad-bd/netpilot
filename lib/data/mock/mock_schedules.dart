// MOCK DATA, FOR UI DEVELOPMENT ONLY (Phase 2). Example schedules matching
// PRD §5.2. Loaded only while the mock backend is active.

import 'package:flutter/material.dart';

import '../../core/models/schedule_model.dart';

const _devA = 'mac:d2:7a:39:06:05:df';
const _devB = 'mac:d2:09:22:23:62:1f';

final List<ScheduleModel> mockSchedules = [
  const ScheduleModel(
    id: 's1',
    deviceId: _devA,
    days: ScheduleDays.weekdays,
    start: TimeOfDay(hour: 9, minute: 0),
    end: TimeOfDay(hour: 18, minute: 0),
    downloadLimitBps: 5000000,
    uploadLimitBps: 2000000,
  ),
  const ScheduleModel(
    id: 's2',
    deviceId: _devA,
    days: ScheduleDays.everyDay,
    start: TimeOfDay(hour: 18, minute: 0),
    end: TimeOfDay(hour: 22, minute: 0),
    downloadLimitBps: 10000000,
    uploadLimitBps: 3000000,
  ),
  const ScheduleModel(
    id: 's3',
    deviceId: _devA,
    days: ScheduleDays.everyDay,
    start: TimeOfDay(hour: 22, minute: 0),
    end: TimeOfDay(hour: 9, minute: 0),
    downloadLimitBps: 2000000,
    uploadLimitBps: 1000000,
  ),
  const ScheduleModel(
    id: 's4',
    deviceId: _devB,
    days: ScheduleDays.weekends,
    start: TimeOfDay(hour: 0, minute: 0),
    end: TimeOfDay(hour: 23, minute: 59),
    action: ScheduleAction.block,
    enabled: false,
  ),
];
