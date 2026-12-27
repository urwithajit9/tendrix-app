// The shapes of Canopy's REST API (crates/wire in the main repository) that the
// app reads. The hub's local API serves the same ones (HUB-063).
//
// Times are Unix seconds. What the hub does not know is null, never a zero.
import 'dart:convert';

typedef Json = Map<String, Object?>;

List<T> _list<T>(Object? raw, T Function(Json) read) => [
  for (final item in raw as List<Object?>? ?? const []) read(item! as Json),
];

List<int> _ints(Object? raw) => [
  for (final n in raw as List<Object?>? ?? const []) (n! as num).toInt(),
];

double? _double(Object? raw) => (raw as num?)?.toDouble();
int? _int(Object? raw) => (raw as num?)?.toInt();

class Site {
  const Site({
    required this.id,
    required this.name,
    this.holdUntil,
    this.away = false,
    this.zones = const [],
    this.devices = const [],
    this.safety = const Safety(),
  });

  factory Site.fromJson(Json json) => Site(
    id: json['id']! as String,
    name: json['name']! as String,
    holdUntil: _int(json['hold_until']),
    away: json['away'] as bool? ?? false,
    zones: _list(json['zones'], Zone.fromJson),
    devices: _list(json['devices'], Device.fromJson),
    safety: Safety.fromJson(json['safety'] as Json? ?? const {}),
  );

  final String id;
  final String name;

  /// Null when not on hold; 0 means until a person resumes (PRD-012).
  final int? holdUntil;
  final bool away;
  final List<Zone> zones;
  final List<Device> devices;
  final Safety safety;
}

enum ZoneMode { watch, ask, auto }

class Zone {
  const Zone({
    required this.id,
    required this.name,
    required this.profileKey,
    required this.valve,
    required this.mode,
    this.fallback = false,
    this.sensorIds = const [],
    this.state = const ZoneState(),
  });

  factory Zone.fromJson(Json json) => Zone(
    id: _int(json['id'])!,
    name: json['name']! as String,
    profileKey: json['profile_key']! as String,
    valve: _int(json['valve'])!,
    mode: ZoneMode.values.byName(json['mode']! as String),
    fallback: json['fallback'] as bool? ?? false,
    sensorIds: _ints(json['sensor_ids']),
    state: ZoneState.fromJson(json['state']! as Json),
  );

  final int id;
  final String name;
  final String profileKey;
  final int valve;
  final ZoneMode mode;

  /// Auto waters cautiously when readings stop (PRD-010).
  final bool fallback;
  final List<int> sensorIds;
  final ZoneState state;
}

class ZoneState {
  const ZoneState({
    this.moisturePct,
    this.moistureAt,
    this.moistureStale = true,
    this.wateringNow = false,
    this.inCycle = false,
    this.approved = false,
    this.wateredTodayS = 0,
    this.lastWateringEnd,
  });

  factory ZoneState.fromJson(Json json) => ZoneState(
    moisturePct: _double(json['moisture_pct']),
    moistureAt: _int(json['moisture_at']),
    moistureStale: json['moisture_stale']! as bool,
    wateringNow: json['watering_now']! as bool,
    inCycle: json['in_cycle']! as bool,
    approved: json['approved']! as bool,
    wateredTodayS: _int(json['watered_today_s'])!,
    lastWateringEnd: _int(json['last_watering_end']),
  );

  final double? moisturePct;
  final int? moistureAt;
  final bool moistureStale;
  final bool wateringNow;
  final bool inCycle;
  final bool approved;
  final int wateredTodayS;
  final int? lastWateringEnd;
}

class Safety {
  const Safety({this.lockedOut, this.faultedValves = const [], this.at});

  factory Safety.fromJson(Json json) => Safety(
    lockedOut: switch (json['locked_out']) {
      final Json alarm => Alarm.fromJson(alarm),
      _ => null,
    },
    faultedValves: _ints(json['faulted_valves']),
    at: _int(json['at']),
  );

  /// The alarm that stopped all watering, or null if watering is permitted.
  final Alarm? lockedOut;
  final List<int> faultedValves;

  /// When Heartwood last spoke. Null is "unknown", never "safe".
  final int? at;
}

class Alarm {
  const Alarm(this.kind, {this.sensor, this.valve});

  factory Alarm.fromJson(Json json) => Alarm(
    json['kind']! as String,
    sensor: _int(json['sensor']),
    valve: _int(json['valve']),
  );

  /// As in `wire::AlarmView`: `leak`, `unexpected_flow`, `no_flow`…
  final String kind;
  final int? sensor;
  final int? valve;

  bool sameAs(Alarm other) =>
      kind == other.kind && sensor == other.sensor && valve == other.valve;
}

class Device {
  const Device({
    required this.id,
    required this.name,
    required this.kind,
    required this.fwVersion,
    required this.online,
    this.lastSeen,
    this.batteryMv,
    this.rssiDbm,
  });

  factory Device.fromJson(Json json) => Device(
    id: json['id']! as String,
    name: json['name']! as String,
    kind: json['kind']! as String,
    fwVersion: json['fw_version']! as String,
    online: json['online']! as bool,
    lastSeen: _int(json['last_seen']),
    batteryMv: _int(json['battery_mv']),
    rssiDbm: _int(json['rssi_dbm']),
  );

  final String id;
  final String name;
  final String kind;
  final String fwVersion;
  final bool online;
  final int? lastSeen;
  final int? batteryMv;
  final int? rssiDbm;
}

/// A plant profile from the Almanac: the moisture it should be kept between.
class Profile {
  const Profile({
    required this.key,
    required this.name,
    required this.low,
    required this.high,
  });

  factory Profile.fromJson(Json json) => Profile(
    key: json['key']! as String,
    name: json['name']! as String,
    low: _double(json['moisture_low'])!,
    high: _double(json['moisture_high'])!,
  );

  final String key;
  final String name;
  final double low;
  final double high;
}

/// What a sensor measures: its number at Canopy, its name at the hub.
enum ReadingKind {
  moisture(1, 'moisture'),
  flow(7, 'flow'),
  tank(8, 'tank_level');

  const ReadingKind(this.canopy, this.hub);
  final int canopy;
  final String hub;
}

/// The hub's flow meter and tank report under this number.
const hubSensor = 0;

enum Role { owner, member, guest }

class Member {
  const Member({
    required this.account,
    required this.email,
    required this.role,
    this.expiresAt,
  });

  factory Member.fromJson(Json json) => Member(
    account: json['account_id']! as String,
    email: json['email']! as String,
    role: Role.values.byName(json['role']! as String),
    expiresAt: _int(json['expires_at']),
  );

  final String account;
  final String email;
  final Role role;
  final int? expiresAt;
}

class Point {
  const Point(this.at, this.value);
  factory Point.fromJson(Json json) =>
      Point(_int(json['at'])!, _double(json['value'])!);

  final int at;
  final double value;
}

class SiteEvent {
  const SiteEvent({required this.at, required this.kind, required this.body});

  factory SiteEvent.fromJson(Json json) => SiteEvent(
    at: _int(json['at'])!,
    kind: json['kind']! as String,
    body: _body(json['body_b64']! as String),
  );

  // Canopy sends JSON here and the hub's local API sends protobuf (a known gap
  // in HUB-063), so a body that cannot be read is empty rather than an error.
  static Json _body(String raw) {
    try {
      final body = jsonDecode(utf8.decode(base64.decode(raw)));
      return body is Json ? body : const {};
    } on FormatException {
      return const {};
    }
  }

  final int at;
  final String kind;
  final Json body;

  int? get zone => _int(body['zone']);
  int? get valve => _int(body['valve']);
  int? get ranS => _int(body['ran_s']);
}

enum CommandStatus { pending, done, rejected }

/// What became of a command (CLD-031). `done` means that it was carried out.
class CommandResult {
  const CommandResult(this.status, [this.reason]);

  factory CommandResult.fromJson(Json json) => CommandResult(
    CommandStatus.values.byName(json['status']! as String),
    json['detail'] as String?,
  );

  final CommandStatus status;
  final String? reason;
}
