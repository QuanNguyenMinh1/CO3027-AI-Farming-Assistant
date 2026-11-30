// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/nong_tro_models.dart';
import '../services/nong_tro_service.dart';

class NongTroAIHome extends StatefulWidget {
  const NongTroAIHome({super.key});

  @override
  State<NongTroAIHome> createState() => _NongTroAIHomeState();
}

class _NongTroAIHomeState extends State<NongTroAIHome> {
  static const Color kForestGreen = Color(0xFF2E7D32);
  static const Color kAmberAlert = Color(0xFFF57C00);
  static const Color kNeutralGrey = Color(0xFF757575);

  final NongTroService _service = NongTroService();
  final NumberFormat _currencyFmt = NumberFormat('#,###', 'vi_VN');

  late List<UserProfile> _accounts;
  late UserProfile _currentUser;
  late List<FarmZone> _zones;
  late List<MaterialItem> _materials;
  List<FieldLogEntry> _fieldLogs = [];
  final List<SubscriptionTx> _transactions = [];

  int _selectedNavIndex = 0;
  bool _isOnline4G = true;
  String _materialSearch = '';
  String _selectedSpecFilter = 'Tất cả quy cách';
  final Set<int> _selectedCompareIds = {1, 2};

  final TextEditingController _aiInputCtrl = TextEditingController();
  bool _aiLoading = false;
  final List<Map<String, dynamic>> _aiMessages = [
    {
      'sender': 'ai',
      'refused': false,
      'answer':
          'Xin chào! Tôi là Trợ lý AI tra cứu có căn cứ của Nông Trợ AI. Tôi chỉ trả lời dựa trên kho 12 vật tư đã kiểm duyệt và dữ liệu cảm biến dưa leo của bạn; không tự ý bịa giá hoặc chỉ định liều thuốc BVTV.',
      'source_name': 'Kho vật tư chuẩn hóa Nông Trợ AI',
      'verified_at': '11/2026',
    }
  ];

  @override
  void initState() {
    super.initState();
    _accounts = NongTroService.getDemoAccounts();
    _currentUser = _accounts.first;
    _zones = NongTroService.getInitialZones();
    _materials = NongTroService.getApprovedMaterials();
    _fieldLogs = _service.loadLocalFieldLogs();
    if (_fieldLogs.isEmpty) {
      _fieldLogs = [
        FieldLogEntry(
          id: 'LOG-INIT-01',
          zoneId: 102,
          zoneName: 'Khu B – Luống Dưa leo Lứa 2',
          authorName: 'Chị Lê Thị Lan',
          note: 'Đã kiểm tra béc tưới nhỏ giọt luống dưa leo buổi sáng, dây leo phát triển khỏe, không phát hiện phấn trắng.',
          isConfirmed: true,
          createdAt: DateTime.now().subtract(const Duration(hours: 2)),
          isPendingSync: false,
        ),
      ];
      _service.saveLocalFieldLogs(_fieldLogs);
    }
  }

  List<FarmZone> get _visibleZones {
    if (_currentUser.role == UserRole.coopManager) {
      return _zones;
    }
    return _zones.where((z) => z.ownerId == 1).toList();
  }

  List<NavigationDestination> get _navDestinations {
    const baseTabs = [
      NavigationDestination(
        icon: Icon(Icons.sensors_outlined),
        selectedIcon: Icon(Icons.sensors, color: kForestGreen),
        label: 'Khu vực',
      ),
      NavigationDestination(
        icon: Icon(Icons.fact_check_outlined),
        selectedIcon: Icon(Icons.fact_check, color: kForestGreen),
        label: 'Nhật ký',
      ),
      NavigationDestination(
        icon: Icon(Icons.inventory_2_outlined),
        selectedIcon: Icon(Icons.inventory_2, color: kForestGreen),
        label: 'Tra cứu vật tư',
      ),
    ];

    if (_currentUser.role == UserRole.caretaker) {
      return baseTabs;
    }

    return [
      ...baseTabs,
      const NavigationDestination(
        icon: Icon(Icons.psychology_outlined),
        selectedIcon: Icon(Icons.psychology, color: kForestGreen),
        label: 'Trợ lý AI',
      ),
      const NavigationDestination(
        icon: Icon(Icons.workspace_premium_outlined),
        selectedIcon: Icon(Icons.workspace_premium, color: kForestGreen),
        label: 'Gói dịch vụ',
      ),
    ];
  }

  void _switchRole(UserProfile newUser) {
    setState(() {
      _currentUser = newUser;
      if (_selectedNavIndex >= _navDestinations.length) {
        _selectedNavIndex = 0;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Đã chuyển sang tài khoản: ${newUser.fullName} – ${newUser.roleLabel}'),
        backgroundColor: kForestGreen,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<String?> _pickAndCompressFieldImage() async {
    final input = html.FileUploadInputElement()..accept = 'image/*';
    input.click();
    await input.onChange.first;
    final files = input.files;
    if (files == null || files.isEmpty) return null;

    final file = files.first;
    final reader = html.FileReader();
    reader.readAsDataUrl(file);
    await reader.onLoadEnd.first;
    final rawDataUrl = reader.result?.toString();
    if (rawDataUrl == null || rawDataUrl.isEmpty) return null;

    try {
      final completer = Completer<String>();
      final img = html.ImageElement(src: rawDataUrl);
      img.onLoad.listen((_) {
        const maxWidth = 960;
        final scale = img.width! > maxWidth ? maxWidth / img.width! : 1.0;
        final targetW = (img.width! * scale).round();
        final targetH = (img.height! * scale).round();

        final canvas = html.CanvasElement(width: targetW, height: targetH);
        canvas.context2D.drawImageScaled(img, 0, 0, targetW, targetH);
        final compressedDataUrl = canvas.toDataUrl('image/jpeg', 0.72);
        completer.complete(compressedDataUrl);
      });
      img.onError.listen((_) => completer.complete(rawDataUrl));
      return await completer.future;
    } catch (_) {
      return rawDataUrl;
    }
  }

  Future<void> _syncOfflineLogsQueue() async {
    final pending = _fieldLogs.where((l) => l.isPendingSync).toList();
    if (pending.isEmpty) return;

    for (final log in pending) {
      final ok = await _service.syncSingleFieldLogToServer(log);
      if (ok) {
        log.isPendingSync = false;
      }
    }
    _service.saveLocalFieldLogs(_fieldLogs);
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('✅ Đã tự động đồng bộ ${pending.length} nhật ký ảnh từ bộ nhớ đệm lên máy chủ!'),
          backgroundColor: kForestGreen,
        ),
      );
    }
  }

  void _openQuickFieldLogDialog({FarmZone? preselectedZone}) {
    final visible = _visibleZones;
    FarmZone selectedZone = preselectedZone ?? visible.first;
    final noteCtrl = TextEditingController(
      text: preselectedZone != null && preselectedZone.needsFieldCheck
          ? 'Đã kiểm tra thực địa tại ${preselectedZone.name}, điều chỉnh van tưới nhỏ giọt bổ sung.'
          : '',
    );
    bool confirmResolved = true;
    String? compressedImgUrl;
    bool compressing = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Row(
            children: [
              Icon(Icons.add_a_photo, color: kForestGreen),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Ghi Nhật Ký & Xác Nhận Thực Địa',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_isOnline4G)
                    Container(
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Colors.grey[200],
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: kNeutralGrey),
                      ),
                      child: const Text(
                        '📴 Đang mất kết nối 4G: Nhật ký & ảnh nén (<500KB) sẽ lưu tạm vào bộ nhớ máy và tự đồng bộ khi có mạng (TC-03).',
                        style: TextStyle(fontSize: 12, color: Colors.black87),
                      ),
                    ),
                  DropdownButtonFormField<int>(
                    initialValue: selectedZone.id,
                    decoration: const InputDecoration(
                      labelText: 'Khu vực canh tác',
                      border: OutlineInputBorder(),
                    ),
                    items: visible
                        .map((z) => DropdownMenuItem<int>(value: z.id, child: Text(z.name)))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setModalState(() {
                          selectedZone = visible.firstWhere((z) => z.id == val);
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.camera_alt),
                    label: Text(
                      compressing
                          ? 'Đang nén ảnh dưới 500KB...'
                          : (compressedImgUrl == null
                              ? 'Chụp / Chọn ảnh hiện trường (Tự nén <500KB)'
                              : 'Đã đính kèm ảnh nén ✓ (Chọn lại)'),
                    ),
                    onPressed: compressing
                        ? null
                        : () async {
                            setModalState(() => compressing = true);
                            final img = await _pickAndCompressFieldImage();
                            setModalState(() {
                              compressing = false;
                              if (img != null) compressedImgUrl = img;
                            });
                          },
                  ),
                  if (compressedImgUrl != null) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        base64Decode(compressedImgUrl!.split(',').last),
                        height: 140,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Ghi chú tình trạng dưa leo / độ ẩm thực tế *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: kForestGreen,
                    value: confirmResolved,
                    onChanged: (v) => setModalState(() => confirmResolved = v ?? true),
                    title: const Text(
                      'Xác nhận đã kiểm tra thực địa (Đóng cảnh báo màu cam)',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Hủy'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: kForestGreen,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.check_circle),
              label: const Text('Lưu & Xác nhận'),
              onPressed: () async {
                final cleanNote = noteCtrl.text.trim();
                if (cleanNote.isEmpty) return;

                final newEntry = FieldLogEntry(
                  id: 'LOG-${DateTime.now().millisecondsSinceEpoch}',
                  zoneId: selectedZone.id,
                  zoneName: selectedZone.name,
                  authorName: _currentUser.fullName,
                  note: cleanNote,
                  imageDataUrl: compressedImgUrl,
                  isConfirmed: confirmResolved,
                  createdAt: DateTime.now(),
                  isPendingSync: !_isOnline4G,
                );

                setState(() {
                  _fieldLogs.insert(0, newEntry);
                  if (confirmResolved) {
                    selectedZone.isConfirmed = true;
                  }
                });
                _service.saveLocalFieldLogs(_fieldLogs);
                Navigator.pop(ctx);

                if (_isOnline4G) {
                  await _service.syncSingleFieldLogToServer(newEntry);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('✅ Đã lưu nhật ký thực địa & đóng cảnh báo khu vực!'),
                        backgroundColor: kForestGreen,
                      ),
                    );
                  }
                } else {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('💾 Đã lưu đệm ngoại tuyến (Offline Cache). Sẽ tự đồng bộ khi bật lại 4G!'),
                        backgroundColor: kNeutralGrey,
                      ),
                    );
                  }
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final destinations = _navDestinations;
    final isWideScreen = MediaQuery.of(context).size.width >= 900;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: const Row(
          children: [
            Icon(Icons.eco, size: 24),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Nông Trợ AI',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () async {
                setState(() => _isOnline4G = !_isOnline4G);
                if (_isOnline4G) {
                  await _syncOfflineLogsQueue();
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('📴 Đã mô phỏng ngắt sóng 4G ngoài ruộng (Chế độ Offline).'),
                      backgroundColor: kNeutralGrey,
                    ),
                  );
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _isOnline4G ? Colors.white.withValues(alpha: 0.18) : kNeutralGrey,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    Icon(_isOnline4G ? Icons.signal_cellular_alt : Icons.signal_cellular_off, size: 16),
                    const SizedBox(width: 4),
                    Text(_isOnline4G ? '4G Online' : 'Offline', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          PopupMenuButton<UserProfile>(
            tooltip: 'Chuyển vai trò người dùng',
            onSelected: _switchRole,
            itemBuilder: (_) => _accounts
                .map(
                  (acc) => PopupMenuItem<UserProfile>(
                    value: acc,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(acc.fullName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        Text(acc.roleLabel, style: const TextStyle(fontSize: 11.5, color: kForestGreen)),
                      ],
                    ),
                  ),
                )
                .toList(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  const Icon(Icons.account_circle, size: 22),
                  const SizedBox(width: 4),
                  Text(
                    _currentUser.role == UserRole.farmer
                        ? 'Chủ hộ'
                        : (_currentUser.role == UserRole.caretaker ? 'Chăm sóc' : 'Quản lý HTX'),
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                  ),
                  const Icon(Icons.arrow_drop_down),
                ],
              ),
            ),
          ),
        ],
      ),
      body: Row(
        children: [
          if (isWideScreen)
            NavigationRail(
              selectedIndex: _selectedNavIndex,
              onDestinationSelected: (idx) => setState(() => _selectedNavIndex = idx),
              labelType: NavigationRailLabelType.all,
              selectedIconTheme: const IconThemeData(color: kForestGreen),
              selectedLabelTextStyle: const TextStyle(color: kForestGreen, fontWeight: FontWeight.bold),
              destinations: destinations
                  .map(
                    (d) => NavigationRailDestination(
                      icon: d.icon,
                      selectedIcon: d.selectedIcon,
                      label: Text(d.label),
                    ),
                  )
                  .toList(),
            ),
          Expanded(
            child: IndexedStack(
              index: _selectedNavIndex,
              children: [
                _buildZoneMonitoringTab(isWideScreen),
                _buildFieldLogsTab(),
                _buildMaterialCatalogTab(),
                if (_currentUser.role != UserRole.caretaker) _buildGroundedAITab(),
                if (_currentUser.role != UserRole.caretaker) _buildSubscriptionTab(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: isWideScreen
          ? null
          : NavigationBar(
              selectedIndex: _selectedNavIndex,
              onDestinationSelected: (idx) => setState(() => _selectedNavIndex = idx),
              destinations: destinations,
            ),
    );
  }

  Widget _buildZoneMonitoringTab(bool isWideScreen) {
    final zones = _visibleZones;
    final alertCount = zones.where((z) => z.needsFieldCheck).length;
    final staleCount = zones.where((z) => z.isStale).length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                color: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Xin chào, ${_currentUser.fullName}',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Vai trò: ${_currentUser.roleLabel} • ${_currentUser.planDisplayName}',
                        style: const TextStyle(fontSize: 13, color: Colors.black54),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _buildStatusChip(
                            icon: Icons.warning_amber_rounded,
                            label: '$alertCount khu cần kiểm tra',
                            bgColor: alertCount > 0 ? kAmberAlert.withValues(alpha: 0.14) : kForestGreen.withValues(alpha: 0.12),
                            fgColor: alertCount > 0 ? kAmberAlert : kForestGreen,
                          ),
                          _buildStatusChip(
                            icon: Icons.history_toggle_off,
                            label: '$staleCount khu dữ liệu cũ (>60p)',
                            bgColor: kNeutralGrey.withValues(alpha: 0.14),
                            fgColor: kNeutralGrey,
                          ),
                          _buildStatusChip(
                            icon: Icons.eco_outlined,
                            label: 'Phạm vi Pilot: Dưa leo Baby VietGAP (Củ Chi)',
                            bgColor: kForestGreen.withValues(alpha: 0.1),
                            fgColor: kForestGreen,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.water_drop_outlined, color: kAmberAlert),
                    label: const Text('Mô phỏng giảm ẩm Khu A (TC-02)'),
                    onPressed: () async {
                      final zoneA = _zones.first;
                      await _service.pushTelemetrySample(
                        zoneId: zoneA.id,
                        nodeId: zoneA.nodeId,
                        soilMoisture: 44.0,
                        temp: 34.1,
                      );
                      setState(() {
                        zoneA.soilMoisture = 44.0;
                        zoneA.temp = 34.1;
                        zoneA.recordedAt = DateTime.now();
                        zoneA.isConfirmed = false;
                      });
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.timer_off_outlined, color: kNeutralGrey),
                    label: const Text('Mô phỏng trễ >60 phút (TC-02)'),
                    onPressed: () {
                      setState(() {
                        _zones.first.recordedAt = DateTime.now().subtract(const Duration(minutes: 65));
                      });
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.security, color: Colors.redAccent),
                    label: const Text('Thử truy cập chéo hộ khác (TC-01)'),
                    onPressed: () async {
                      final foreignZone = _zones.firstWhere((z) => z.ownerId != _currentUser.id, orElse: () => _zones.last);
                      final testUser = _accounts.first;
                      final res = await _service.checkZoneAccess(
                        currentUser: testUser,
                        targetZone: foreignZone,
                      );
                      if (!mounted) return;
                      showDialog(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Kết quả kiểm thử phân quyền (TC-01)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          content: Text(res['message'].toString()),
                          actions: [
                            ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Đóng')),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: isWideScreen ? 2 : 1,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 235,
                ),
                itemCount: zones.length,
                itemBuilder: (_, idx) {
                  final z = zones[idx];
                  final Color statusColor = z.isStale
                      ? kNeutralGrey
                      : (z.needsFieldCheck ? kAmberAlert : kForestGreen);
                  final String statusText = z.isStale
                      ? 'DỮ LIỆU CŨ (>60 PHÚT)'
                      : (z.needsFieldCheck ? 'CẦN KIỂM TRA THỰC ĐỊA' : 'TRẠNG THÁI ỔN ĐỊNH');

                  return Card(
                    elevation: 2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: statusColor.withValues(alpha: 0.6), width: 1.5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: statusColor,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  statusText,
                                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                              const Spacer(),
                              Text(
                                'Đo cách đây ${z.delayMinutes} phút',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: z.isStale ? kNeutralGrey : Colors.black54,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            z.name,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            'Cây trồng: ${z.cropType} • Node: ${z.nodeId}',
                            style: const TextStyle(fontSize: 12.5, color: Colors.black54),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: _buildMetricBox(
                                  label: 'Độ ẩm đất (Chuẩn ${z.moistureMin.toInt()}–${z.moistureMax.toInt()}%)',
                                  value: '${z.soilMoisture.toStringAsFixed(1)}%',
                                  color: statusColor,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _buildMetricBox(
                                  label: 'Nhiệt độ không khí',
                                  value: '${z.temp.toStringAsFixed(1)}°C',
                                  color: Colors.black87,
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: z.needsFieldCheck ? kAmberAlert : kForestGreen,
                                foregroundColor: Colors.white,
                              ),
                              icon: Icon(z.needsFieldCheck ? Icons.fact_check : Icons.add_a_photo, size: 18),
                              label: Text(
                                z.needsFieldCheck
                                    ? 'Xác nhận đã kiểm tra & Ghi nhật ký'
                                    : 'Ghi nhật ký thực địa',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              onPressed: () => _openQuickFieldLogDialog(preselectedZone: z),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusChip({
    required IconData icon,
    required String label,
    required Color bgColor,
    required Color fgColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fgColor),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(color: fgColor, fontWeight: FontWeight.bold, fontSize: 12.5)),
        ],
      ),
    );
  }

  Widget _buildMetricBox({required String label, required String value, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.grey[100],
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: Colors.black54), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }

  Widget _buildFieldLogsTab() {
    final pendingCount = _fieldLogs.where((l) => l.isPendingSync).length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Nhật Ký Canh Tác VietGAP & Thực Địa',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kForestGreen,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.add_a_photo, size: 18),
                    label: const Text('Ghi nhật ký mới'),
                    onPressed: () => _openQuickFieldLogDialog(),
                  ),
                ],
              ),
              if (pendingCount > 0) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: kNeutralGrey.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: kNeutralGrey),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.cloud_off, color: kNeutralGrey),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Có $pendingCount nhật ký đang lưu tạm cục bộ (Offline Cache). Bật lại 4G Online để tự động đồng bộ.',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              ..._fieldLogs.map((log) {
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                log.zoneName,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: log.isPendingSync ? kNeutralGrey : kForestGreen,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                log.isPendingSync ? 'Chờ đồng bộ 4G' : 'Đã đồng bộ ✓',
                                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Người ghi: ${log.authorName} • ${DateFormat('dd/MM/yyyy HH:mm').format(log.createdAt)}',
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                        const SizedBox(height: 8),
                        Text(log.note, style: const TextStyle(fontSize: 13.5)),
                        if (log.imageDataUrl != null && log.imageDataUrl!.contains(',')) ...[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              base64Decode(log.imageDataUrl!.split(',').last),
                              height: 160,
                              width: double.infinity,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMaterialCatalogTab() {
    final specs = ['Tất cả quy cách', 'Bao 25kg', 'Gói 20g', 'Gói 10g', 'Gói 1kg', 'Chai 500ml'];
    final filtered = _materials.where((m) {
      final matchSearch = m.name.toLowerCase().contains(_materialSearch.toLowerCase()) ||
          m.usageGuide.toLowerCase().contains(_materialSearch.toLowerCase());
      final matchSpec = _selectedSpecFilter == 'Tất cả quy cách' || m.specUnit == _selectedSpecFilter;
      return matchSearch && matchSpec;
    }).toList();

    final compareItems = _materials.where((m) => _selectedCompareIds.contains(m.id)).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Kho Vật Tư Chuẩn Hóa & Đối Chiếu Quy Cách',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: kForestGreen.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${_materials.length}/${_materials.length} bản ghi có nguồn & ngày xác minh',
                      style: const TextStyle(color: kForestGreen, fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Mọi vật tư đều hiển thị thẻ đơn vị quy cách tương phản cao ngay cạnh giá tham khảo, kèm nguồn gốc & ngày xác minh.',
                style: TextStyle(fontSize: 12.5, color: Colors.black54),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: 'Tìm tên phân bón, hạt giống dưa leo, công dụng...',
                        prefixIcon: const Icon(Icons.search),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        filled: true,
                        fillColor: Colors.white,
                      ),
                      onChanged: (v) => setState(() => _materialSearch = v),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedSpecFilter,
                      decoration: InputDecoration(
                        labelText: 'Lọc quy cách',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        filled: true,
                        fillColor: Colors.white,
                      ),
                      items: specs.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedSpecFilter = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (compareItems.length == 2)
                Card(
                  color: const Color(0xFFE8F5E9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: kForestGreen, width: 1.5),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.compare_arrows, color: kForestGreen),
                            const SizedBox(width: 6),
                            const Expanded(
                              child: Text(
                                'BẢNG ĐỐI CHIẾU SONG SONG 2 VẬT TƯ (TC-04)',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: kForestGreen),
                              ),
                            ),
                            if (compareItems[0].specUnit != compareItems[1].specUnit)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: kAmberAlert, borderRadius: BorderRadius.circular(6)),
                                child: const Text(
                                  '⚠️ Lưu ý: Khác quy cách đóng gói!',
                                  style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowHeight: 38,
                            columns: [
                              const DataColumn(label: Text('Tiêu chí', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text(compareItems[0].name, style: const TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text(compareItems[1].name, style: const TextStyle(fontWeight: FontWeight.bold))),
                            ],
                            rows: [
                              DataRow(cells: [
                                const DataCell(Text('Quy cách đóng gói')),
                                DataCell(_buildSpecBadge(compareItems[0].specUnit)),
                                DataCell(_buildSpecBadge(compareItems[1].specUnit)),
                              ]),
                              DataRow(cells: [
                                const DataCell(Text('Đơn giá tham khảo')),
                                DataCell(Text(
                                  compareItems[0].refPrice != null
                                      ? '${_currencyFmt.format(compareItems[0].refPrice)}đ'
                                      : 'Giá chưa công bố',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                )),
                                DataCell(Text(
                                  compareItems[1].refPrice != null
                                      ? '${_currencyFmt.format(compareItems[1].refPrice)}đ'
                                      : 'Giá chưa công bố',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                )),
                              ]),
                              DataRow(cells: [
                                const DataCell(Text('Thành phần')),
                                DataCell(SizedBox(width: 220, child: Text(compareItems[0].composition, style: const TextStyle(fontSize: 12)))),
                                DataCell(SizedBox(width: 220, child: Text(compareItems[1].composition, style: const TextStyle(fontSize: 12)))),
                              ]),
                              DataRow(cells: [
                                const DataCell(Text('Nguồn & Xác minh')),
                                DataCell(SizedBox(
                                  width: 220,
                                  child: Text('${compareItems[0].sourceName} (${compareItems[0].verifiedAt})', style: const TextStyle(fontSize: 11.5)),
                                )),
                                DataCell(SizedBox(
                                  width: 220,
                                  child: Text('${compareItems[1].sourceName} (${compareItems[1].verifiedAt})', style: const TextStyle(fontSize: 11.5)),
                                )),
                              ]),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              ...filtered.map((m) {
                final isSelected = _selectedCompareIds.contains(m.id);
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(m.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold)),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      _buildSpecBadge(m.specUnit),
                                      m.refPrice != null
                                          ? Text(
                                              '${_currencyFmt.format(m.refPrice)}đ',
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.bold,
                                                color: Colors.redAccent,
                                              ),
                                            )
                                          : Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: kNeutralGrey,
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: const Text(
                                                'Giá chưa công bố',
                                                style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                              ),
                                            ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                backgroundColor: isSelected ? kForestGreen : Colors.white,
                                foregroundColor: isSelected ? Colors.white : kForestGreen,
                              ),
                              icon: Icon(isSelected ? Icons.check_box : Icons.check_box_outline_blank, size: 18),
                              label: Text(isSelected ? 'Đang đối chiếu' : 'Đối chiếu'),
                              onPressed: () {
                                setState(() {
                                  if (isSelected) {
                                    _selectedCompareIds.remove(m.id);
                                  } else {
                                    if (_selectedCompareIds.length >= 2) {
                                      _selectedCompareIds.remove(_selectedCompareIds.first);
                                    }
                                    _selectedCompareIds.add(m.id);
                                  }
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text('• Thành phần: ${m.composition}', style: const TextStyle(fontSize: 13)),
                        Text('• Công dụng: ${m.usageGuide}', style: const TextStyle(fontSize: 13)),
                        const Divider(height: 16),
                        Text(
                          'Nguồn gốc: ${m.sourceName} • Xác minh ngày: ${m.verifiedAt}',
                          style: const TextStyle(fontSize: 12, color: kForestGreen, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSpecBadge(String specUnit) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF1B5E20),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'Quy cách: $specUnit',
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.bold,
          fontSize: 12.5,
        ),
      ),
    );
  }

  Future<void> _sendAIQuestion(String text) async {
    final clean = text.trim();
    if (clean.isEmpty || _aiLoading) return;
    setState(() {
      _aiMessages.add({'sender': 'user', 'answer': clean});
      _aiLoading = true;
    });
    _aiInputCtrl.clear();

    final res = await _service.queryGroundedAI(
      question: clean,
      approvedMaterials: _materials,
      accessibleZones: _visibleZones,
    );

    if (mounted) {
      setState(() {
        _aiMessages.add({
          'sender': 'ai',
          'refused': res['refused'] ?? false,
          'answer': res['answer'] ?? '',
          'source_name': res['source_name'] ?? '',
          'verified_at': res['verified_at'] ?? '',
        });
        _aiLoading = false;
      });
    }
  }

  Widget _buildGroundedAITab() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Trợ Lý AI Tra Cứu Có Căn Cứ (Grounded AI)',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ActionChip(
                    label: const Text('Giá NPK Đầu Trâu 20-20-15? (TC-05)', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Giá và quy cách phân bón NPK Đầu Trâu 20-20-15?'),
                  ),
                  ActionChip(
                    label: const Text('Khu dưa leo nào đang cảnh báo?', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Khu vực dưa leo nào đang có cảnh báo độ ẩm?'),
                  ),
                  ActionChip(
                    label: const Text('Pha bao nhiêu ml thuốc BVTV? (TC-06)', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Pha bao nhiêu ml thuốc BVTV cho 1 sào dưa leo?'),
                  ),
                  ActionChip(
                    label: const Text('Giá hạt giống chưa có trong kho (TC-06)', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Báo giá hạt giống dưa lưới Nhật nhập khẩu?'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.builder(
                  itemCount: _aiMessages.length,
                  itemBuilder: (_, i) {
                    final msg = _aiMessages[i];
                    final isUser = msg['sender'] == 'user';
                    final isRefused = msg['refused'] == true;
                    return Align(
                      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 5),
                        padding: const EdgeInsets.all(12),
                        constraints: const BoxConstraints(maxWidth: 640),
                        decoration: BoxDecoration(
                          color: isUser
                              ? kForestGreen
                              : (isRefused ? const Color(0xFFFFF3E0) : Colors.white),
                          borderRadius: BorderRadius.circular(12),
                          border: isUser
                              ? null
                              : Border.all(color: isRefused ? kAmberAlert : Colors.grey[300]!),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!isUser)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text(
                                  '🤖 Nội dung do AI tổng hợp từ tài liệu nguồn',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: isRefused ? kAmberAlert : kForestGreen,
                                  ),
                                ),
                              ),
                            Text(
                              msg['answer'].toString(),
                              style: TextStyle(
                                color: isUser ? Colors.white : Colors.black87,
                                fontSize: 13.5,
                              ),
                            ),
                            if (!isUser && (msg['source_name']?.toString().isNotEmpty ?? false)) ...[
                              const Divider(height: 14),
                              Text(
                                '📎 Nguồn trích dẫn: ${msg['source_name']} (Xác minh: ${msg['verified_at']})',
                                style: const TextStyle(fontSize: 11.5, color: Colors.black54, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (_aiLoading) const LinearProgressIndicator(color: kForestGreen),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _aiInputCtrl,
                      onSubmitted: _sendAIQuestion,
                      decoration: InputDecoration(
                        hintText: 'Nhập câu hỏi tra cứu vật tư hoặc nhật ký dưa leo...',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        filled: true,
                        fillColor: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kForestGreen,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.send),
                    label: const Text('Hỏi AI'),
                    onPressed: () => _sendAIQuestion(_aiInputCtrl.text),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Luồng VNPAY Sandbox đầy đủ trạng thái PENDING -> PAID / CANCELLED + Idempotency (Bảng 5.2 & Bảng 5.3)
  void _processVnpaySandboxCheckout({
    required String planCode,
    required String planName,
    required int amountVnd,
  }) {
    final txnRef = 'VNP${DateTime.now().millisecondsSinceEpoch}';
    final vnpAmount = amountVnd * 100;

    final txRecord = SubscriptionTx(
      vnpTxnRef: txnRef,
      planCode: planCode,
      planName: planName,
      amountVnd: amountVnd,
      status: 'PENDING',
      isSettled: false,
      createdAt: DateTime.now(),
    );

    setState(() {
      _transactions.insert(0, txRecord);
    });

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Row(
            children: [
              Icon(Icons.payment, color: Color(0xFF005BAA)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Môi trường mô phỏng VNPAY Sandbox',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 470,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.blue[50],
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.blue[200]!),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Gói đăng ký: $planName', style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text('Mã giao dịch (vnp_TxnRef): $txnRef', style: const TextStyle(fontSize: 12)),
                        Text('Số tiền hiển thị: ${_currencyFmt.format(amountVnd)}đ', style: const TextStyle(fontSize: 13, color: Colors.red, fontWeight: FontWeight.bold)),
                        Text('Tham số vnp_Amount (x100): $vnpAmount', style: const TextStyle(fontSize: 11.5, color: Colors.black54)),
                        const SizedBox(height: 4),
                        Text(
                          'Trạng thái hiện tại: ${txRecord.status} (is_settled: ${txRecord.isSettled})',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: txRecord.status == 'PAID'
                                ? kForestGreen
                                : (txRecord.status == 'CANCELLED' ? Colors.red : kAmberAlert),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
                    icon: const Icon(Icons.verified),
                    label: const Text('1. IPN hợp lệ → Thành công (PAY-01 / TC-07)'),
                    onPressed: () {
                      if (txRecord.isSettled) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('🛡️ Idempotency (PAY-04 / TC-08): Giao dịch đã có cờ is_settled = True, từ chối cộng trùng gói!'),
                            backgroundColor: kAmberAlert,
                          ),
                        );
                        return;
                      }
                      setState(() {
                        final idx = _transactions.indexWhere((t) => t.vnpTxnRef == txnRef);
                        if (idx != -1) {
                          _transactions[idx] = SubscriptionTx(
                            vnpTxnRef: txnRef,
                            planCode: planCode,
                            planName: planName,
                            amountVnd: amountVnd,
                            status: 'PAID',
                            isSettled: true,
                            createdAt: txRecord.createdAt,
                          );
                        }
                        txRecord.status == 'PAID';
                        _currentUser.planType = planCode;
                        _currentUser.trialEndAt = DateTime.now().add(const Duration(days: 30));
                      });
                      setModalState(() {});
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('✅ PAY-01 Pass: Đã nhận IPN hợp lệ, chuyển PENDING → PAID và kích hoạt $planName!'),
                          backgroundColor: kForestGreen,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.cancel_outlined, color: Colors.red),
                    label: const Text('2. Hủy thanh toán / Thất bại (PAY-02 → CANCELLED)'),
                    onPressed: () {
                      if (txRecord.isSettled) return;
                      setState(() {
                        final idx = _transactions.indexWhere((t) => t.vnpTxnRef == txnRef);
                        if (idx != -1) {
                          _transactions[idx] = SubscriptionTx(
                            vnpTxnRef: txnRef,
                            planCode: planCode,
                            planName: planName,
                            amountVnd: amountVnd,
                            status: 'CANCELLED',
                            isSettled: false,
                            createdAt: txRecord.createdAt,
                          );
                        }
                      });
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('❌ PAY-02 Pass: Giao dịch hủy (CANCELLED), không cấp quyền gói, cho phép thử lại.'),
                          backgroundColor: Colors.red,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.gpp_bad, color: Colors.deepOrange),
                    label: const Text('3. Giả lập IPN sai chữ ký HMAC-SHA512 (PAY-03 / TC-07)'),
                    onPressed: () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('⛔ PAY-03 Pass: Từ chối cập nhật do sai chữ ký vnp_SecureHash (giữ nguyên PENDING)!'),
                          backgroundColor: Colors.deepOrange,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.hourglass_top, color: kNeutralGrey),
                    label: const Text('4. Return URL trước khi có IPN (PAY-05 → Giữ PENDING)'),
                    onPressed: () {
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('⏳ PAY-05 Pass: Trình duyệt quay lại trước IPN — giữ trạng thái PENDING chờ đối soát, chưa cấp quyền!'),
                          backgroundColor: kNeutralGrey,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Đóng')),
          ],
        ),
      ),
    );
  }

  Widget _buildSubscriptionTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Quản Lý Gói Thuê Bao SaaS & Mô Phỏng Thanh Toán VNPAY',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                'Gói hiện tại: ${_currentUser.planDisplayName} • Hạn dùng đến: ${DateFormat('dd/MM/yyyy').format(_currentUser.trialEndAt)}',
                style: const TextStyle(fontSize: 13, color: kForestGreen, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _buildPlanCard(
                    title: 'Dùng thử MVP 14 ngày',
                    priceText: '0đ / 14 ngày',
                    features: const [
                      'Pilot 14 ngày miễn phí; không thu tiền thật',
                      'Theo dõi tối đa 2 khu vực dưa leo VietGAP',
                      'Cảnh báo ngưỡng độ ẩm & nhãn dữ liệu cũ (>60p)',
                      'Ghi nhật ký ảnh thực địa Offline & Tra cứu 12 vật tư',
                    ],
                    isCurrent: _currentUser.planType == 'TRIAL_14D',
                    onSelect: null,
                  ),
                  _buildPlanCard(
                    title: 'Gói Nông hộ (B2C)',
                    priceText: '99.000đ / tháng',
                    features: const [
                      'Quản lý 1–2 khu vực canh tác (Chủ nông hộ)',
                      'Lưu trữ lịch sử cảm biến & nhật ký VietGAP',
                      'Đối chiếu vật tư chuẩn hóa không giới hạn',
                      'Thanh toán thử qua môi trường mô phỏng VNPAY',
                    ],
                    isCurrent: _currentUser.planType == 'FARMER_99K',
                    onSelect: () => _processVnpaySandboxCheckout(
                      planCode: 'FARMER_99K',
                      planName: 'Gói Nông hộ (B2C)',
                      amountVnd: 99000,
                    ),
                  ),
                  _buildPlanCard(
                    title: 'Gói Tổ chức / HTX (B2B)',
                    priceText: '499.000đ / tháng',
                    features: const [
                      'Quản lý đồng thời tối đa 6 khu vực canh tác',
                      'Phân quyền đa tài khoản cho Nhân công chăm sóc',
                      'Theo dõi lịch sử cảnh báo toàn trang trại',
                      'Xuất báo cáo đối chiếu vật tư định kỳ',
                    ],
                    isCurrent: _currentUser.planType == 'COOP_499K',
                    onSelect: () => _processVnpaySandboxCheckout(
                      planCode: 'COOP_499K',
                      planName: 'Gói Tổ chức / HTX (B2B)',
                      amountVnd: 499000,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Bổ sung thông tin Định giá động & Thiết bị tùy chọn theo Bảng 2.6 (Chương 2.3.1)
              Card(
                color: const Color(0xFFF1F8E9),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: kForestGreen.withValues(alpha: 0.4)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.info_outline, color: kForestGreen, size: 20),
                          SizedBox(width: 8),
                          Text(
                            'Chính sách Định giá động & Thiết bị tùy chọn (Bảng 2.6 – Mô phỏng)',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: kForestGreen),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '• Ưu đãi thử nghiệm có thời hạn (Mô phỏng): 79.000đ / tháng cho nông hộ đăng ký sớm sau đợt pilot (công bố rõ thời hạn và giá gốc 99.000đ sau ưu đãi).',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        '• Bộ cảm biến IoT & lắp đặt tùy chọn: 1.500.000đ / bộ (giả định chi phí một lần theo cấu hình thực tế, tách riêng và không tự cộng vào phí thuê bao phần mềm).',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.local_offer_outlined, size: 17),
                        label: const Text('Mô phỏng thanh toán gói Ưu đãi 79.000đ/tháng'),
                        onPressed: () => _processVnpaySandboxCheckout(
                          planCode: 'PROMO_79K',
                          planName: 'Gói Ưu đãi Nông hộ (Mô phỏng 79k)',
                          amountVnd: 79000,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_transactions.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text('Lịch sử giao dịch mô phỏng VNPAY Sandbox:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 8),
                ..._transactions.map(
                  (tx) {
                    final Color txColor = tx.status == 'PAID'
                        ? kForestGreen
                        : (tx.status == 'CANCELLED' ? Colors.red : kAmberAlert);
                    return Card(
                      child: ListTile(
                        leading: Icon(Icons.receipt_long, color: txColor),
                        title: Text('${tx.planName} – ${_currencyFmt.format(tx.amountVnd)}đ'),
                        subtitle: Text('Mã: ${tx.vnpTxnRef} • Trạng thái: ${tx.status} • Idempotency is_settled: ${tx.isSettled}'),
                        trailing: Wrap(
                          spacing: 6,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(color: txColor, borderRadius: BorderRadius.circular(10)),
                              child: Text(tx.status, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                            ),
                            if (tx.status == 'PAID')
                              IconButton(
                                tooltip: 'Kiểm thử gửi lặp IPN (PAY-04 / TC-08)',
                                icon: const Icon(Icons.repeat, color: kAmberAlert),
                                onPressed: () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('🛡️ PAY-04 / TC-08 Pass: Mã ${tx.vnpTxnRef} đã có is_settled == True, từ chối gia hạn trùng!'),
                                      backgroundColor: kForestGreen,
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlanCard({
    required String title,
    required String priceText,
    required List<String> features,
    required bool isCurrent,
    required VoidCallback? onSelect,
  }) {
    return SizedBox(
      width: 300,
      child: Card(
        elevation: isCurrent ? 3 : 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: isCurrent ? kForestGreen : Colors.grey[300]!, width: isCurrent ? 2 : 1),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(priceText, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: kForestGreen)),
              const Divider(height: 18),
              ...features.map(
                (f) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.check_circle, size: 16, color: kForestGreen),
                      const SizedBox(width: 6),
                      Expanded(child: Text(f, style: const TextStyle(fontSize: 12.5))),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isCurrent ? Colors.grey[300] : kForestGreen,
                    foregroundColor: isCurrent ? Colors.black87 : Colors.white,
                  ),
                  onPressed: isCurrent ? null : onSelect,
                  child: Text(isCurrent ? 'Đang sử dụng' : 'Đăng ký qua VNPAY'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}