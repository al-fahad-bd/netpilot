// Demo data for README screenshots: the mock backend's devices and history,
// presented as the real app looks with the background service running.
// Nothing here is used by the app itself.
import 'package:netpilot/core/models/device_model.dart';
import 'package:netpilot/core/models/network_models.dart';
import 'package:netpilot/data/mock/mock_network_backend.dart';

class DemoBackend extends MockNetworkBackend {
  @override
  bool get isMock => false;

  @override
  Future<ShaperCapabilities> getCapabilities() async => const ShaperCapabilities(
    backendName: 'PF + dummynet (privileged helper)',
    available: true,
    supportsDownloadLimit: true,
    supportsUploadLimit: true,
    supportsBlocking: true,
    supportsGlobalBudget: true,
    supportsScheduling: true,
  );

  @override
  Future<NetworkStatusModel> getNetworkStatus() async => const NetworkStatusModel(
    internetAvailable: true,
    internetSharingEnabled: true,
    wifiInterfaceAvailable: true,
    ethernetInterfaceAvailable: true,
    trafficShapingAvailable: true,
    helperServiceRunning: true,
    upstreamInterface: 'en0',
    lanInterface: 'bridge100',
    subnet: '192.168.2.0/24',
    gateway: '192.168.2.1',
  );

  @override
  Future<ServiceStatusModel> getServiceStatus() async => ServiceStatusModel(
    state: ServiceState.enabled,
    running: true,
    embedded: true,
    teamSigned: true,
    version: '0.7.1',
    pid: 412,
    startedAt: DateTime.now().subtract(const Duration(hours: 6)),
    managedDevices: 5,
  );

  /// Plausible live rates per device, so the device views aren't all zeros.
  static const _rates = <int>[4200000, 1850000, 920000, 2600000, 310000, 0, 140000, 0];

  @override
  Future<List<DeviceModel>> getDevices() async {
    final list = await super.getDevices();
    return [
      for (final (i, d) in list.indexed)
        d.copyWith(
          statsAvailable: d.isConnected,
          currentDownloadBps: d.isBlocked || !d.isConnected ? 0 : _rates[i % _rates.length],
          currentUploadBps: d.isBlocked || !d.isConnected ? 0 : _rates[i % _rates.length] ~/ 6,
          totalDownloadedBytes: d.isConnected ? 380000000 + i * 97000000 : 0,
          totalUploadedBytes: d.isConnected ? 41000000 + i * 12000000 : 0,
          policyState: d.isBlocked || d.isLimited ? PolicyState.verified : PolicyState.none,
        ),
    ];
  }
}
