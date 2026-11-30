/// Model representing live Android battery status and health.
class BatteryInfo {
  final int level;
  final int scale;
  final int percentage;
  final bool isCharging;
  final String chargeType; // 'ac', 'usb', 'wireless', 'none'
  final double? temperatureC;
  final double? voltageV;
  final String health; // 'good', 'overheat', 'dead', 'over_voltage', 'cold', 'unknown'

  const BatteryInfo({
    required this.level,
    required this.scale,
    required this.percentage,
    required this.isCharging,
    required this.chargeType,
    this.temperatureC,
    this.voltageV,
    required this.health,
  });

  factory BatteryInfo.fromMap(Map<String, dynamic> map) {
    return BatteryInfo(
      level: (map['level'] as num?)?.toInt() ?? -1,
      scale: (map['scale'] as num?)?.toInt() ?? -1,
      percentage: (map['percentage'] as num?)?.toInt() ?? -1,
      isCharging: map['is_charging'] == true,
      chargeType: map['charge_type']?.toString() ?? 'none',
      temperatureC: (map['temperature_c'] as num?)?.toDouble(),
      voltageV: (map['voltage_v'] as num?)?.toDouble(),
      health: map['health']?.toString() ?? 'unknown',
    );
  }

  Map<String, dynamic> toMap() => {
        'percentage': percentage,
        'is_charging': isCharging,
        'charge_type': chargeType,
        'temperature_c': temperatureC,
        'voltage_v': voltageV,
        'health': health,
      };

  @override
  String toString() =>
      '$percentage% (${isCharging ? "Charging via $chargeType" : "Discharging"}, ${temperatureC ?? "N/A"}°C)';
}

