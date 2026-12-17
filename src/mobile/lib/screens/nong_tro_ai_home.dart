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
  final List<JsonMap> _aiMessages = [
    {
      'sender': 'ai',
      'refused': false,
      'answer':
          'Xin chào! Tôi là Trợ lý AI của Nông Trợ AI. Tôi hỗ trợ tra cứu độ ẩm đất thực tế tại các khu vực canh tác và thông số vật tư đã kiểm duyệt có trích dẫn nguồn.',
      'source_name': 'Hệ thống dữ liệu chuẩn hóa Nông Trợ AI',
      'verified_at': 'Thời gian thực',
    }
  ];

  @override
  void initState() {
    super.initState();
    _accounts = NongTroService.getAccounts();
    _currentUser = _accounts.first;
    _zones = NongTroService.getInitialZones();
    _materials = NongTroService.getApprovedMaterials();
    _fieldLogs = _service.loadLocalFieldLogs();
    if (_fieldLogs.isEmpty) {
      _fieldLogs = [
        FieldLogEntry(
          id: 'LOG-INIT-01',
          zoneId: 102,
          zoneName: 'Khu B – Luống Rau màu hữu cơ',
          authorName: 'Chị Lê Thị Lan',
          note: 'Đã kiểm tra hệ thống tưới nhỏ giọt buổi sáng, độ ẩm đất ổn định, cây sinh trưởng đồng đều.',
          isConfirmed: true,
          createdAt: DateTime.now().subtract(const Duration(hours: 2)),
          isPendingSync: false,
        ),
      ];
      _service.saveLocalFieldLogs(_fieldLogs);
    }
  }

  List<FarmZone> get _visibleZones {
    return _zones.where((z) => z.canAccess(_currentUser)).toList();
  }

  List<NavigationDestination> _buildNavDestinations(bool isMobile) {
    final baseTabs = [
      const NavigationDestination(
        icon: Icon(Icons.sensors_outlined),
        selectedIcon: Icon(Icons.sensors, color: kForestGreen),
        label: 'Khu vực',
      ),
      const NavigationDestination(
        icon: Icon(Icons.fact_check_outlined),
        selectedIcon: Icon(Icons.fact_check, color: kForestGreen),
        label: 'Nhật ký',
      ),
      NavigationDestination(
        icon: const Icon(Icons.inventory_2_outlined),
        selectedIcon: const Icon(Icons.inventory_2, color: kForestGreen),
        label: isMobile ? 'Vật tư' : 'Tra cứu vật tư',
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
      NavigationDestination(
        icon: const Icon(Icons.workspace_premium_outlined),
        selectedIcon: const Icon(Icons.workspace_premium, color: kForestGreen),
        label: isMobile ? 'Gói cước' : 'Gói dịch vụ',
      ),
    ];
  }

  void _switchRole(UserProfile newUser) {
    final isMobile = MediaQuery.of(context).size.width < 600;
    setState(() {
      _currentUser = newUser;
      final maxLen = _buildNavDestinations(isMobile).length;
      if (_selectedNavIndex >= maxLen) {
        _selectedNavIndex = 0;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Đang đăng nhập: ${newUser.fullName} (${newUser.roleLabel})'),
        backgroundColor: kForestGreen,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<String?> _compressSingleHtmlFile(html.File file) async {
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

  Future<StringList> _pickAndCompressMultipleFieldImages() async {
    final input = html.FileUploadInputElement()
      ..accept = 'image/*'
      ..multiple = true;
    input.click();
    await input.onChange.first;
    final files = input.files;
    if (files == null || files.isEmpty) return [];

    final StringList results = [];
    for (final file in files) {
      final compressed = await _compressSingleHtmlFile(file);
      if (compressed != null) {
        results.add(compressed);
      }
    }
    return results;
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
          content: Text('✅ Đã đồng bộ ${pending.length} nhật ký ảnh lên máy chủ lưu trữ MinIO!'),
          backgroundColor: kForestGreen,
        ),
      );
    }
  }

  void _openAssignCaretakerDialog(FarmZone zone) {
    final caretakers = _accounts.where((u) => u.role == UserRole.caretaker).toList();
    final isMobile = MediaQuery.of(context).size.width < 600;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 40, vertical: 20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Row(
            children: [
              const Icon(Icons.manage_accounts, color: kForestGreen),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Phân quyền – ${zone.name}',
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Chọn nhân sự chăm sóc được phép theo dõi độ ẩm và ghi nhật ký thực địa tại khu vực này:',
                    style: TextStyle(fontSize: 13, color: Colors.black54),
                  ),
                  const SizedBox(height: 12),
                  ...caretakers.map((ct) {
                    final isAssigned = zone.assignedCaretakerIds.contains(ct.id);
                    return CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      activeColor: kForestGreen,
                      value: isAssigned,
                      title: Text(ct.fullName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                      subtitle: Text('Tài khoản: @${ct.username} • Quyền xem & ghi nhật ký', style: const TextStyle(fontSize: 12)),
                      onChanged: (val) async {
                        final assign = val ?? false;
                        await _service.assignCaretakerToZone(
                          requester: _currentUser,
                          zone: zone,
                          caretakerId: ct.id,
                          assign: assign,
                        );
                        setModalState(() {});
                        setState(() {});
                      },
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Hoàn tất'),
            ),
          ],
        ),
      ),
    );
  }

  void _openQuickFieldLogDialog({FarmZone? preselectedZone}) {
    final visible = _visibleZones;
    if (visible.isEmpty) return;
    final isMobile = MediaQuery.of(context).size.width < 600;

    FarmZone selectedZone = preselectedZone ?? visible.first;
    final noteCtrl = TextEditingController(
      text: preselectedZone != null && preselectedZone.needsFieldCheck
          ? 'Đã kiểm tra thực địa tại ${preselectedZone.name}, điều chỉnh hệ thống tưới bổ sung.'
          : '',
    );
    bool confirmResolved = true;
    final StringList selectedImages = [];
    bool compressing = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 40, vertical: 20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Row(
            children: [
              Icon(Icons.add_a_photo, color: kForestGreen),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Ghi Nhật Ký & Xác Nhận Thực Địa',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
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
                        '📴 Đang ngoại tuyến (Offline): Nhật ký & bộ ảnh nén (<500KB/ảnh) sẽ lưu tạm trên thiết bị và tự động tải lên MinIO khi có mạng.',
                        style: TextStyle(fontSize: 12, color: Colors.black87),
                      ),
                    ),
                  DropdownButtonFormField<int>(
                    isExpanded: true,
                    initialValue: selectedZone.id,
                    decoration: const InputDecoration(
                      labelText: 'Khu vực canh tác',
                      border: OutlineInputBorder(),
                    ),
                    items: visible
                        .map((z) => DropdownMenuItem<int>(
                              value: z.id,
                              child: Text(z.name, overflow: TextOverflow.ellipsis),
                            ))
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
                    icon: const Icon(Icons.photo_library),
                    label: Text(
                      compressing
                          ? 'Đang tối ưu dung lượng ảnh...'
                          : (selectedImages.isEmpty
                              ? 'Chọn / Chụp ảnh hiện trường'
                              : 'Thêm ảnh khác (Đã chọn ${selectedImages.length} ảnh)'),
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: compressing
                        ? null
                        : () async {
                            setModalState(() => compressing = true);
                            final imgs = await _pickAndCompressMultipleFieldImages();
                            setModalState(() {
                              compressing = false;
                              selectedImages.addAll(imgs);
                            });
                          },
                  ),
                  if (selectedImages.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 100,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: selectedImages.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, index) {
                          final imgData = selectedImages[index];
                          return Stack(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.memory(
                                  base64Decode(imgData.split(',').last),
                                  width: 110,
                                  height: 100,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Positioned(
                                top: 4,
                                right: 4,
                                child: InkWell(
                                  onTap: () => setModalState(() => selectedImages.removeAt(index)),
                                  child: Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: const BoxDecoration(
                                      color: Colors.black54,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.close, size: 14, color: Colors.white),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Ghi chú tình trạng thực tế *',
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
                      'Xác nhận đã kiểm tra thực địa (Đóng cảnh báo)',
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
              label: const Text('Lưu nhật ký'),
              onPressed: () async {
                final cleanNote = noteCtrl.text.trim();
                if (cleanNote.isEmpty) return;

                final newEntry = FieldLogEntry(
                  id: 'LOG-${DateTime.now().millisecondsSinceEpoch}',
                  zoneId: selectedZone.id,
                  zoneName: selectedZone.name,
                  authorName: _currentUser.fullName,
                  note: cleanNote,
                  imageDataUrls: StringList.from(selectedImages),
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
                      SnackBar(
                        content: Text('✅ Đã lưu nhật ký (${selectedImages.length} ảnh) lên hệ thống MinIO!'),
                        backgroundColor: kForestGreen,
                      ),
                    );
                  }
                } else {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('💾 Đã lưu đệm ngoại tuyến. Sẽ tự đồng bộ khi có kết nối mạng!'),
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
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 600;
    final isWideScreen = screenWidth >= 900;
    final destinations = _buildNavDestinations(isMobile);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: isMobile ? 10 : 14,
        title: Row(
          children: [
            Icon(Icons.eco, size: isMobile ? 20 : 24),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Nông Trợ AI',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: isMobile ? 16 : 18),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () async {
                setState(() => _isOnline4G = !_isOnline4G);
                if (_isOnline4G) {
                  await _syncOfflineLogsQueue();
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('📴 Chế độ ngoại tuyến: Dữ liệu ghi mới sẽ lưu tạm trên máy.'),
                      backgroundColor: kNeutralGrey,
                    ),
                  );
                }
              },
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 10, vertical: 5),
                decoration: BoxDecoration(
                  color: _isOnline4G ? Colors.white.withValues(alpha: 0.18) : kNeutralGrey,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_isOnline4G ? Icons.signal_cellular_alt : Icons.signal_cellular_off, size: 15),
                    const SizedBox(width: 4),
                    Text(
                      _isOnline4G ? (isMobile ? 'Online' : 'Trực tuyến') : (isMobile ? 'Offline' : 'Ngoại tuyến'),
                      style: TextStyle(fontSize: isMobile ? 11 : 12, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          PopupMenuButton<UserProfile>(
            tooltip: 'Chuyển tài khoản',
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
              padding: EdgeInsets.symmetric(horizontal: isMobile ? 6 : 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.account_circle, size: isMobile ? 20 : 22),
                  const SizedBox(width: 4),
                  Text(
                    _currentUser.role == UserRole.farmer
                        ? 'Chủ hộ'
                        : (_currentUser.role == UserRole.caretaker ? 'Chăm sóc' : (isMobile ? 'HTX' : 'Quản lý HTX')),
                    style: TextStyle(fontSize: isMobile ? 11.5 : 12.5, fontWeight: FontWeight.bold),
                  ),
                  const Icon(Icons.arrow_drop_down, size: 20),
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
                _buildZoneMonitoringTab(isMobile, isWideScreen),
                _buildFieldLogsTab(isMobile),
                _buildMaterialCatalogTab(isMobile),
                if (_currentUser.role != UserRole.caretaker) _buildGroundedAITab(isMobile, screenWidth),
                if (_currentUser.role != UserRole.caretaker) _buildSubscriptionTab(isMobile),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: isWideScreen
          ? null
          : NavigationBar(
              height: 66,
              selectedIndex: _selectedNavIndex,
              onDestinationSelected: (idx) => setState(() => _selectedNavIndex = idx),
              destinations: destinations,
            ),
    );
  }

  Widget _buildZoneMonitoringTab(bool isMobile, bool isWideScreen) {
    final zones = _visibleZones;
    final alertCount = zones.where((z) => z.needsFieldCheck).length;
    final staleCount = zones.where((z) => z.isStale).length;
    final canManageCaretakers = _currentUser.role != UserRole.caretaker;

    return SingleChildScrollView(
      padding: EdgeInsets.all(isMobile ? 10 : 14),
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
                  padding: EdgeInsets.all(isMobile ? 12 : 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Xin chào, ${_currentUser.fullName}',
                        style: TextStyle(fontSize: isMobile ? 15 : 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Vai trò: ${_currentUser.roleLabel} • ${_currentUser.planDisplayName}',
                        style: const TextStyle(fontSize: 12.5, color: Colors.black54),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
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
                            icon: Icons.grid_view_rounded,
                            label: 'Đang theo dõi ${zones.length} khu vực',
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
              if (zones.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Icon(Icons.lock_outline, size: 40, color: kNeutralGrey),
                        SizedBox(height: 8),
                        Text(
                          'Chưa có khu vực nào được phân quyền cho tài khoản này.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Vui lòng liên hệ Chủ nông hộ hoặc Quản lý HTX để được chỉ định khu vực chăm sóc.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: Colors.black54),
                        ),
                      ],
                    ),
                  ),
                )
              else if (isWideScreen)
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    mainAxisExtent: canManageCaretakers ? 275 : 235,
                  ),
                  itemCount: zones.length,
                  itemBuilder: (_, idx) => _buildSingleZoneCard(zones[idx], isMobile, isWideScreen, canManageCaretakers),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: zones.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) => _buildSingleZoneCard(zones[idx], isMobile, isWideScreen, canManageCaretakers),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSingleZoneCard(FarmZone z, bool isMobile, bool isWideScreen, bool canManageCaretakers) {
    final Color statusColor = z.isStale
        ? kNeutralGrey
        : (z.needsFieldCheck ? kAmberAlert : kForestGreen);
    final String statusText = z.isStale
        ? 'DỮ LIỆU CŨ (>60 PHÚT)'
        : (z.needsFieldCheck ? 'CẦN KIỂM TRA THỰC ĐỊA' : 'TRẠNG THÁI ỔN ĐỊNH');

    final assignedNames = _accounts
        .where((u) => z.assignedCaretakerIds.contains(u.id))
        .map((u) => u.fullName.split('(').first.trim())
        .join(', ');

    return Card(
      elevation: 2,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: statusColor.withValues(alpha: 0.6), width: 1.5),
      ),
      child: Padding(
        padding: EdgeInsets.all(isMobile ? 12 : 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusColor,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    statusText,
                    style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.bold),
                  ),
                ),
                Text(
                  'Đo cách đây ${z.delayMinutes} phút',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: z.isStale ? kNeutralGrey : Colors.black54,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              z.name,
              style: TextStyle(fontSize: isMobile ? 15 : 16, fontWeight: FontWeight.bold),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              'Nhóm cây trồng: ${z.cropType} • Cảm biến: ${z.nodeId}',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
            if (canManageCaretakers) ...[
              const SizedBox(height: 4),
              Text(
                'Phụ trách: ${assignedNames.isEmpty ? "Chưa chỉ định" : assignedNames}',
                style: const TextStyle(fontSize: 12, color: kForestGreen, fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _buildMetricBox(
                    label: isMobile
                        ? 'Độ ẩm (${z.moistureMin.toInt()}–${z.moistureMax.toInt()}%)'
                        : 'Độ ẩm đất (Chuẩn ${z.moistureMin.toInt()}–${z.moistureMax.toInt()}%)',
                    value: '${z.soilMoisture.toStringAsFixed(1)}%',
                    color: statusColor,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildMetricBox(
                    label: isMobile ? 'Nhiệt độ' : 'Nhiệt độ không khí',
                    value: '${z.temp.toStringAsFixed(1)}°C',
                    color: Colors.black87,
                  ),
                ),
              ],
            ),
            if (isWideScreen) const Spacer() else const SizedBox(height: 12),
            if (isMobile && canManageCaretakers)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: z.needsFieldCheck ? kAmberAlert : kForestGreen,
                      foregroundColor: Colors.white,
                    ),
                    icon: Icon(z.needsFieldCheck ? Icons.fact_check : Icons.add_a_photo, size: 17),
                    label: Text(
                      z.needsFieldCheck ? 'Xác nhận & Ghi nhật ký' : 'Ghi nhật ký thực địa',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    onPressed: () => _openQuickFieldLogDialog(preselectedZone: z),
                  ),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.person_add_alt_1, size: 17),
                    label: const Text('Phân quyền chăm sóc', style: TextStyle(fontSize: 13)),
                    onPressed: () => _openAssignCaretakerDialog(z),
                  ),
                ],
              )
            else
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: z.needsFieldCheck ? kAmberAlert : kForestGreen,
                        foregroundColor: Colors.white,
                      ),
                      icon: Icon(z.needsFieldCheck ? Icons.fact_check : Icons.add_a_photo, size: 17),
                      label: Text(
                        z.needsFieldCheck ? 'Xác nhận & Ghi nhật ký' : 'Ghi nhật ký',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                      ),
                      onPressed: () => _openQuickFieldLogDialog(preselectedZone: z),
                    ),
                  ),
                  if (canManageCaretakers) ...[
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.person_add_alt_1, size: 17),
                      label: const Text('Phân quyền', style: TextStyle(fontSize: 12.5)),
                      onPressed: () => _openAssignCaretakerDialog(z),
                    ),
                  ],
                ],
              ),
          ],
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: fgColor),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(color: fgColor, fontWeight: FontWeight.bold, fontSize: 12)),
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

  Widget _buildFieldLogsTab(bool isMobile) {
    final pendingCount = _fieldLogs.where((l) => l.isPendingSync).length;

    return SingleChildScrollView(
      padding: EdgeInsets.all(isMobile ? 10 : 14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Nhật Ký Canh Tác & Hiện Trường',
                    style: TextStyle(fontSize: isMobile ? 15.5 : 17, fontWeight: FontWeight.bold),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kForestGreen,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.add_a_photo, size: 17),
                    label: Text(isMobile ? 'Ghi mới' : 'Ghi nhật ký mới'),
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
                          'Có $pendingCount nhật ký đang lưu tạm trên thiết bị. Chuyển sang trực tuyến để đồng bộ lên MinIO.',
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
                    padding: EdgeInsets.all(isMobile ? 11 : 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                log.zoneName,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: log.isPendingSync ? kNeutralGrey : kForestGreen,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                log.isPendingSync ? 'Chờ đồng bộ' : 'Đã lưu MinIO ✓',
                                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Người ghi: ${log.authorName} • ${DateFormat('dd/MM/yyyy HH:mm').format(log.createdAt)}'
                          '${log.imageDataUrls.isNotEmpty ? " • ${log.imageDataUrls.length} ảnh" : ""}',
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                        const SizedBox(height: 8),
                        Text(log.note, style: const TextStyle(fontSize: 13.5)),
                        if (log.imageDataUrls.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            height: isMobile ? 130 : 150,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: log.imageDataUrls.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 8),
                              itemBuilder: (_, idx) {
                                final img = log.imageDataUrls[idx];
                                if (!img.contains(',')) return const SizedBox.shrink();
                                return ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    base64Decode(img.split(',').last),
                                    height: isMobile ? 130 : 150,
                                    width: isMobile ? 175 : 210,
                                    fit: BoxFit.cover,
                                  ),
                                );
                              },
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

  Widget _buildMaterialCatalogTab(bool isMobile) {
    final specs = ['Tất cả quy cách', 'Bao 25kg', 'Gói 20g', 'Gói 10g', 'Gói 1kg', 'Chai 500ml'];
    final filtered = _materials.where((m) {
      final matchSearch = m.name.toLowerCase().contains(_materialSearch.toLowerCase()) ||
          m.usageGuide.toLowerCase().contains(_materialSearch.toLowerCase());
      final matchSpec = _selectedSpecFilter == 'Tất cả quy cách' || m.specUnit == _selectedSpecFilter;
      return matchSearch && matchSpec;
    }).toList();

    final compareItems = _materials.where((m) => _selectedCompareIds.contains(m.id)).toList();

    final searchField = TextField(
      decoration: InputDecoration(
        hintText: 'Tìm phân bón, hạt giống, công dụng...',
        prefixIcon: const Icon(Icons.search),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
      onChanged: (v) => setState(() => _materialSearch = v),
    );

    final specDropdown = DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: _selectedSpecFilter,
      decoration: InputDecoration(
        labelText: 'Lọc quy cách',
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
      items: specs
          .map((s) => DropdownMenuItem(
                value: s,
                child: Text(s, overflow: TextOverflow.ellipsis),
              ))
          .toList(),
      onChanged: (v) {
        if (v != null) setState(() => _selectedSpecFilter = v);
      },
    );

    return SingleChildScrollView(
      padding: EdgeInsets.all(isMobile ? 10 : 14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Kho Vật Tư Chuẩn Hóa & Đối Chiếu',
                    style: TextStyle(fontSize: isMobile ? 15.5 : 17, fontWeight: FontWeight.bold),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: kForestGreen.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${_materials.length} vật tư xác minh nguồn',
                      style: const TextStyle(color: kForestGreen, fontWeight: FontWeight.bold, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Chuẩn hóa từ danh mục vật tư nông nghiệp được phép lưu hành và bảng giá công bố của nhà sản xuất.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 12),
              if (isMobile)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    searchField,
                    const SizedBox(height: 10),
                    specDropdown,
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(flex: 2, child: searchField),
                    const SizedBox(width: 10),
                    Expanded(child: specDropdown),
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
                    padding: EdgeInsets.all(isMobile ? 10 : 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Icon(Icons.compare_arrows, color: kForestGreen, size: 20),
                            const Text(
                              'BẢNG ĐỐI CHIẾU SONG SONG 2 VẬT TƯ',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: kForestGreen),
                            ),
                            if (compareItems[0].specUnit != compareItems[1].specUnit)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: kAmberAlert, borderRadius: BorderRadius.circular(6)),
                                child: const Text(
                                  '⚠️ Khác quy cách đóng gói!',
                                  style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                          ],
                        ),
                        if (isMobile) ...[
                          const SizedBox(height: 4),
                          const Text(
                            '← Vuốt ngang bảng để xem đầy đủ thông số →',
                            style: TextStyle(fontSize: 11, color: Colors.black54, fontStyle: FontStyle.italic),
                          ),
                        ],
                        const SizedBox(height: 6),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columnSpacing: isMobile ? 16 : 24,
                            headingRowHeight: 38,
                            columns: [
                              const DataColumn(label: Text('Tiêu chí', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(
                                label: SizedBox(
                                  width: isMobile ? 150 : 210,
                                  child: Text(compareItems[0].name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                                ),
                              ),
                              DataColumn(
                                label: SizedBox(
                                  width: isMobile ? 150 : 210,
                                  child: Text(compareItems[1].name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                                ),
                              ),
                            ],
                            rows: [
                              DataRow(cells: [
                                const DataCell(Text('Quy cách')),
                                DataCell(_buildSpecBadge(compareItems[0].specUnit)),
                                DataCell(_buildSpecBadge(compareItems[1].specUnit)),
                              ]),
                              DataRow(cells: [
                                const DataCell(Text('Đơn giá')),
                                DataCell(Text(
                                  compareItems[0].refPrice != null
                                      ? '${_currencyFmt.format(compareItems[0].refPrice)}đ'
                                      : 'Chưa công bố',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                )),
                                DataCell(Text(
                                  compareItems[1].refPrice != null
                                      ? '${_currencyFmt.format(compareItems[1].refPrice)}đ'
                                      : 'Chưa công bố',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                )),
                              ]),
                              DataRow(cells: [
                                const DataCell(Text('Thành phần')),
                                DataCell(SizedBox(
                                  width: isMobile ? 155 : 220,
                                  child: Text(compareItems[0].composition, style: const TextStyle(fontSize: 12)),
                                )),
                                DataCell(SizedBox(
                                  width: isMobile ? 155 : 220,
                                  child: Text(compareItems[1].composition, style: const TextStyle(fontSize: 12)),
                                )),
                              ]),
                              DataRow(cells: [
                                const DataCell(Text('Nguồn gốc')),
                                DataCell(SizedBox(
                                  width: isMobile ? 155 : 220,
                                  child: Text('${compareItems[0].sourceName} (${compareItems[0].verifiedAt})', style: const TextStyle(fontSize: 11.5)),
                                )),
                                DataCell(SizedBox(
                                  width: isMobile ? 155 : 220,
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
                final compareBtn = OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: isSelected ? kForestGreen : Colors.white,
                    foregroundColor: isSelected ? Colors.white : kForestGreen,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  icon: Icon(isSelected ? Icons.check_box : Icons.check_box_outline_blank, size: 17),
                  label: Text(isSelected ? 'Đang đối chiếu' : 'Đối chiếu', style: const TextStyle(fontSize: 12.5)),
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
                );

                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  child: Padding(
                    padding: EdgeInsets.all(isMobile ? 12 : 14),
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
                                  Text(m.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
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
                                                fontSize: 15.5,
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
                                                style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.bold),
                                              ),
                                            ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (!isMobile) ...[
                              const SizedBox(width: 8),
                              compareBtn,
                            ],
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
                        if (isMobile) ...[
                          const SizedBox(height: 10),
                          SizedBox(width: double.infinity, child: compareBtn),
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

  Widget _buildSpecBadge(String specUnit) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF1B5E20),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'Quy cách: $specUnit',
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.bold,
          fontSize: 12,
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

  Widget _buildGroundedAITab(bool isMobile, double screenWidth) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Padding(
          padding: EdgeInsets.all(isMobile ? 10 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Trợ Lý AI Nông Nghiệp Có Căn Cứ',
                style: TextStyle(fontSize: isMobile ? 15.5 : 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ActionChip(
                    label: const Text('Độ ẩm đất các khu vực?', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Độ ẩm đất tại các khu vực canh tác hiện tại là bao nhiêu?'),
                  ),
                  ActionChip(
                    label: const Text('Kiểm tra độ ẩm Khu A', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Độ ẩm đất Khu A hiện tại bao nhiêu?'),
                  ),
                  ActionChip(
                    label: const Text('Giá NPK Đầu Trâu 20-20-15?', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Giá và quy cách phân bón NPK Đầu Trâu 20-20-15?'),
                  ),
                  ActionChip(
                    label: const Text('Hỏi liều lượng thuốc BVTV', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Pha bao nhiêu ml thuốc BVTV cho 1 sào ruộng?'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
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
                        padding: EdgeInsets.all(isMobile ? 10 : 12),
                        constraints: BoxConstraints(
                          maxWidth: isMobile ? screenWidth * 0.85 : 640,
                        ),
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
                                  '🤖 Dữ liệu cảm biến & nguồn xác minh',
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
                                '📎 Nguồn: ${msg['source_name']} (${msg['verified_at']})',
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
                        hintText: isMobile ? 'Nhập câu hỏi về độ ẩm, vật tư...' : 'Hỏi độ ẩm đất từng khu vực hoặc thông tin phân bón...',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (isMobile)
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          backgroundColor: kForestGreen,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => _sendAIQuestion(_aiInputCtrl.text),
                        child: const Icon(Icons.send, size: 20),
                      ),
                    )
                  else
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

  void _processVnpayCheckout({
    required String planCode,
    required String planName,
    required int amountVnd,
  }) {
    final txnRef = 'VNP${DateTime.now().millisecondsSinceEpoch}';
    final vnpAmount = amountVnd * 100;
    final isMobile = MediaQuery.of(context).size.width < 600;

    setState(() {
      _transactions.insert(
        0,
        SubscriptionTx(
          vnpTxnRef: txnRef,
          planCode: planCode,
          planName: planName,
          amountVnd: amountVnd,
          status: 'PENDING',
          isSettled: false,
          createdAt: DateTime.now(),
        ),
      );
    });

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 40, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(Icons.payment, color: Color(0xFF005BAA)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Cổng Thanh Toán VNPAY',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue[50],
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blue[200]!),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Gói dịch vụ: $planName', style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text('Mã giao dịch: $txnRef', style: const TextStyle(fontSize: 12.5)),
                    Text(
                      'Số tiền thanh toán: ${_currencyFmt.format(amountVnd)}đ',
                      style: const TextStyle(fontSize: 14, color: Colors.red, fontWeight: FontWeight.bold),
                    ),
                    Text('Giá trị đối soát VNPAY: $vnpAmount', style: const TextStyle(fontSize: 11.5, color: Colors.black54)),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
                icon: const Icon(Icons.verified),
                label: const Text('Xác nhận thanh toán thành công'),
                onPressed: () {
                  final idx = _transactions.indexWhere((t) => t.vnpTxnRef == txnRef);
                  if (idx != -1 && _transactions[idx].isSettled) return;

                  setState(() {
                    if (idx != -1) {
                      _transactions[idx] = SubscriptionTx(
                        vnpTxnRef: txnRef,
                        planCode: planCode,
                        planName: planName,
                        amountVnd: amountVnd,
                        status: 'PAID',
                        isSettled: true,
                        createdAt: _transactions[idx].createdAt,
                      );
                    }
                    _currentUser.planType = planCode;
                    _currentUser.trialEndAt = DateTime.now().add(const Duration(days: 30));
                  });
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('✅ Thanh toán thành công! Đã kích hoạt $planName.'),
                      backgroundColor: kForestGreen,
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.cancel_outlined, color: Colors.red),
                label: const Text('Hủy giao dịch'),
                onPressed: () {
                  final idx = _transactions.indexWhere((t) => t.vnpTxnRef == txnRef);
                  setState(() {
                    if (idx != -1 && !_transactions[idx].isSettled) {
                      _transactions[idx] = SubscriptionTx(
                        vnpTxnRef: txnRef,
                        planCode: planCode,
                        planName: planName,
                        amountVnd: amountVnd,
                        status: 'CANCELLED',
                        isSettled: false,
                        createdAt: _transactions[idx].createdAt,
                      );
                    }
                  });
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Giao dịch đã được hủy.'),
                      backgroundColor: Colors.red,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Đóng')),
        ],
      ),
    );
  }

  Widget _buildSubscriptionTab(bool isMobile) {
    return SingleChildScrollView(
      padding: EdgeInsets.all(isMobile ? 10 : 14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Quản Lý Gói Dịch Vụ Nông Trợ AI',
                style: TextStyle(fontSize: isMobile ? 15.5 : 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                'Gói hiện tại: ${_currentUser.planDisplayName} • Hạn dùng đến: ${DateFormat('dd/MM/yyyy').format(_currentUser.trialEndAt)}',
                style: const TextStyle(fontSize: 12.5, color: kForestGreen, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _buildPlanCard(
                    isMobile: isMobile,
                    title: 'Gói Dùng thử 14 ngày',
                    priceText: '0đ / 14 ngày',
                    features: const [
                      'Trải nghiệm miễn phí 14 ngày cho nông hộ mới',
                      'Theo dõi tối đa 2 khu vực canh tác',
                      'Cảnh báo ngưỡng độ ẩm & trạng thái cảm biến',
                      'Ghi nhật ký đa ảnh & Tra cứu vật tư chuẩn hóa',
                    ],
                    isCurrent: _currentUser.planType == 'TRIAL_14D',
                    onSelect: null,
                  ),
                  _buildPlanCard(
                    isMobile: isMobile,
                    title: 'Gói Nông hộ (B2C)',
                    priceText: '99.000đ / tháng',
                    features: const [
                      'Quản lý 1–2 khu vực canh tác (Chủ nông hộ)',
                      'Lưu trữ lịch sử cảm biến & nhật ký VietGAP',
                      'Phân quyền cho nhân công chăm sóc vườn',
                      'Thanh toán trực tuyến qua cổng VNPAY',
                    ],
                    isCurrent: _currentUser.planType == 'FARMER_99K',
                    onSelect: () => _processVnpayCheckout(
                      planCode: 'FARMER_99K',
                      planName: 'Gói Nông hộ (B2C)',
                      amountVnd: 99000,
                    ),
                  ),
                  _buildPlanCard(
                    isMobile: isMobile,
                    title: 'Gói Tổ chức / HTX (B2B)',
                    priceText: '499.000đ / tháng',
                    features: const [
                      'Quản lý đồng thời tối đa 6 khu vực canh tác',
                      'Phân quyền đa tài khoản cho nhân công chăm sóc',
                      'Theo dõi lịch sử cảnh báo toàn trang trại',
                      'Xuất báo cáo đối chiếu vật tư định kỳ',
                    ],
                    isCurrent: _currentUser.planType == 'COOP_499K',
                    onSelect: () => _processVnpayCheckout(
                      planCode: 'COOP_499K',
                      planName: 'Gói Tổ chức / HTX (B2B)',
                      amountVnd: 499000,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Card(
                color: const Color(0xFFF1F8E9),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: kForestGreen.withValues(alpha: 0.4)),
                ),
                child: Padding(
                  padding: EdgeInsets.all(isMobile ? 12 : 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.local_offer_outlined, color: kForestGreen, size: 20),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Ưu đãi Nông hộ đăng ký sớm & Thiết bị cảm biến',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: kForestGreen),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '• Gói ưu đãi tháng đầu: 79.000đ / tháng dành cho nông hộ chuyển đổi từ giai đoạn dùng thử (gia hạn tự động hoặc thủ công qua VNPAY).',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        '• Bộ cảm biến độ ẩm đất & nhiệt độ không khí: 1.500.000đ / bộ (chi phí phần cứng một lần, hỗ trợ kỹ thuật viên lắp đặt tận vườn).',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: isMobile ? double.infinity : null,
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.payment, size: 17),
                          label: const Text('Đăng ký gói Ưu đãi 79.000đ/tháng'),
                          onPressed: () => _processVnpayCheckout(
                            planCode: 'PROMO_79K',
                            planName: 'Gói Ưu đãi Nông hộ (79.000đ)',
                            amountVnd: 79000,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_transactions.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text('Lịch sử thanh toán VNPAY:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 8),
                ..._transactions.map(
                  (tx) {
                    final Color txColor = tx.status == 'PAID'
                        ? kForestGreen
                        : (tx.status == 'CANCELLED' ? Colors.red : kAmberAlert);
                    return Card(
                      child: ListTile(
                        leading: Icon(Icons.receipt_long, color: txColor),
                        title: Text('${tx.planName} – ${_currencyFmt.format(tx.amountVnd)}đ', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                        subtitle: Text('Mã: ${tx.vnpTxnRef} • Đối soát: ${tx.isSettled ? "Đã ghi nhận" : "Chưa ghi nhận"}', style: const TextStyle(fontSize: 12)),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: txColor, borderRadius: BorderRadius.circular(10)),
                          child: Text(tx.status, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.bold)),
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
    required bool isMobile,
    required String title,
    required String priceText,
    required StringList features,
    required bool isCurrent,
    required VoidCallback? onSelect,
  }) {
    return SizedBox(
      width: isMobile ? double.infinity : 300,
      child: Card(
        elevation: isCurrent ? 3 : 1,
        margin: EdgeInsets.zero,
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