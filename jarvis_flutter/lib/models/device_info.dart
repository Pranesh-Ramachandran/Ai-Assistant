/// Model representing Android device hardware and OS introspection data.
class DeviceInfo {
  final String model;
  final String manufacturer;
  final String brand;
  final String device;
  final String product;
  final String hardware;
  final String board;
  final String androidVersion;
  final int sdkVersion;
  final String displayBuild;
  final String fingerprint;
  final List<String> supportedAbis;
  final String? nothingOsVersion;
  final bool isNothingPhone;

  const DeviceInfo({
    required this.model,
    required this.manufacturer,
    required this.brand,
    required this.device,
    required this.product,
    required this.hardware,
    required this.board,
    required this.androidVersion,
    required this.sdkVersion,
    required this.displayBuild,
    required this.fingerprint,
    required this.supportedAbis,
    this.nothingOsVersion,
    required this.isNothingPhone,
  });

  factory DeviceInfo.fromMap(Map<String, dynamic> map) {
    return DeviceInfo(
      model: map['model']?.toString() ?? 'Unknown',
      manufacturer: map['manufacturer']?.toString() ?? 'Unknown',
      brand: map['brand']?.toString() ?? 'Unknown',
      device: map['device']?.toString() ?? 'Unknown',
      product: map['product']?.toString() ?? 'Unknown',
      hardware: map['hardware']?.toString() ?? 'Unknown',
      board: map['board']?.toString() ?? 'Unknown',
      androidVersion: map['android_version']?.toString() ?? 'Unknown',
      sdkVersion: (map['sdk_version'] as num?)?.toInt() ?? 0,
      displayBuild: map['display_build']?.toString() ?? 'Unknown',
      fingerprint: map['fingerprint']?.toString() ?? '',
      supportedAbis: (map['supported_abis'] as List?)?.map((e) => e.toString()).toList() ?? [],
      nothingOsVersion: map['nothing_os_version']?.toString(),
      isNothingPhone: map['is_nothing_phone'] == true,
    );
  }

  Map<String, dynamic> toMap() => {
        'model': model,
        'manufacturer': manufacturer,
        'brand': brand,
        'device': device,
        'product': product,
        'hardware': hardware,
        'board': board,
        'android_version': androidVersion,
        'sdk_version': sdkVersion,
        'display_build': displayBuild,
        'supported_abis': supportedAbis,
        'nothing_os_version': nothingOsVersion,
        'is_nothing_phone': isNothingPhone,
      };

  @override
  String toString() =>
      '$manufacturer $model (Android $androidVersion, Nothing OS: ${nothingOsVersion ?? "N/A"})';
}

/// Model representing memory (RAM) allocation.
class MemoryInfo {
  final int totalRamMb;
  final int availableRamMb;
  final int usedRamMb;
  final double usedPercent;
  final bool isLowMemory;
  final int thresholdMb;

  const MemoryInfo({
    required this.totalRamMb,
    required this.availableRamMb,
    required this.usedRamMb,
    required this.usedPercent,
    required this.isLowMemory,
    required this.thresholdMb,
  });

  factory MemoryInfo.fromMap(Map<String, dynamic> map) {
    return MemoryInfo(
      totalRamMb: (map['total_ram_mb'] as num?)?.toInt() ?? 0,
      availableRamMb: (map['available_ram_mb'] as num?)?.toInt() ?? 0,
      usedRamMb: (map['used_ram_mb'] as num?)?.toInt() ?? 0,
      usedPercent: (map['used_percent'] as num?)?.toDouble() ?? 0.0,
      isLowMemory: map['is_low_memory'] == true,
      thresholdMb: (map['threshold_mb'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Model representing storage allocation.
class StorageInfo {
  final double totalGb;
  final double availableGb;
  final double usedGb;
  final String path;

  const StorageInfo({
    required this.totalGb,
    required this.availableGb,
    required this.usedGb,
    required this.path,
  });

  factory StorageInfo.fromMap(Map<String, dynamic> map) {
    return StorageInfo(
      totalGb: (map['total_gb'] as num?)?.toDouble() ?? 0.0,
      availableGb: (map['available_gb'] as num?)?.toDouble() ?? 0.0,
      usedGb: (map['used_gb'] as num?)?.toDouble() ?? 0.0,
      path: map['path']?.toString() ?? '',
    );
  }
}

