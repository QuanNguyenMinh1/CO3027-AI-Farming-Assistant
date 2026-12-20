// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  UserProfile? _loggedInUser;
  bool _isTogglingDemo = false;
  Timer? _zonesPollTimer;
  bool _isPollingZones = false;
  bool _checkingSession = true;
  bool _authLoading = false;
  bool _isRegisterMode = false;
  bool _hidePass = true;
  String? _authError;

  List<UserProfile> _caretakers = [];
  List<FarmZone> _zones = [];
  late List<MaterialItem> _materials;
  List<FieldLogEntry> _fieldLogs = [];
  List<SubscriptionTx> _transactions = [];

  int _selectedNavIndex = 0;
  bool _isOnline = true;
  bool _isSyncingLogs = false;
  bool _checkoutLoading = false;
  String _backendBaseUrl = '';

  final TextEditingController _materialSearchCtrl = TextEditingController();
  String _materialSearch = '';
  String _selectedSpecFilter = 'Tất cả quy cách';
  final Set<int> _selectedCompareIds = {};

  final TextEditingController _loginUserCtrl = TextEditingController();
  final TextEditingController _loginPassCtrl = TextEditingController();
  final TextEditingController _regFullNameCtrl = TextEditingController();
  final TextEditingController _regUserCtrl = TextEditingController();
  final TextEditingController _regPhoneCtrl = TextEditingController();
  final TextEditingController _regPassCtrl = TextEditingController();
  final TextEditingController _regPassConfirmCtrl = TextEditingController();
  UserRole _regRole = UserRole.farmer;

  final TextEditingController _aiInputCtrl = TextEditingController();
  final ScrollController _aiScrollCtrl = ScrollController();
  bool _aiLoading = false;
  List<JsonMap> _aiMessages = [];

  StreamSubscription<html.Event>? _onlineSub;
  StreamSubscription<html.Event>? _offlineSub;

  UserProfile get _currentUser => _loggedInUser!;

  @override
  void initState() {
    super.initState();
    _startZonesPolling();
    _materials = [];
    _loadSupplies();
    _fieldLogs = _service.loadLocalFieldLogs();
    _isOnline = html.window.navigator.onLine ?? true;

    _onlineSub = html.window.onOnline.listen((_) {
      if (!mounted) return;
      setState(() => _isOnline = true);
      _syncOfflineLogsQueue(showEmptyHint: false);
    });
    _offlineSub = html.window.onOffline.listen((_) {
      if (!mounted) return;
      setState(() => _isOnline = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Thiết bị đang mất sóng. Nhật ký mới sẽ tự lưu tạm trên máy.'),
          backgroundColor: kNeutralGrey,
        ),
      );
    });

    _bootstrapApp();
  }

  Future<void> _loadSupplies() async {
    try {
      final items = await _service.fetchSupplies();
      if (!mounted) return;
      setState(() => _materials = items);
    } catch (e) {
      debugPrint('Lỗi tải danh mục vật tư: $e');
    }
  }

  Future<void> _bootstrapApp() async {
    final url = await NongTroService.getBaseUrl();
    if (mounted) setState(() => _backendBaseUrl = url);

    final queryParams = Map<String, String>.from(Uri.base.queryParameters);
    final isVnpayReturn =
        queryParams.containsKey('vnp_TxnRef') && queryParams.containsKey('vnp_SecureHash');

    JsonMap? vnpResult;
    if (isVnpayReturn) {
      vnpResult = await _service.verifyVnpayReturn(queryParams);
      html.window.history.replaceState(null, '', html.window.location.pathname);
    }

    final user = await _service.fetchCurrentUser();
    if (!mounted) return;

    if (user != null) {
      _loggedInUser = user;
      _resetAIChatForCurrentUser();
      await _loadUserData();
      if (isVnpayReturn && _currentUser.role != UserRole.caretaker) {
        _selectedNavIndex = 4;
      }
    }

    if (!mounted) return;
    setState(() => _checkingSession = false);

    if (isVnpayReturn && mounted) {
      _showVnpayReturnNotice(vnpResult);
    }
  }

  void _showVnpayReturnNotice(JsonMap? res) {
    if (res == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không xác minh được phản hồi từ VNPAY. Vui lòng kiểm tra lịch sử giao dịch.'),
          backgroundColor: kAmberAlert,
        ),
      );
      return;
    }
    final status = (res['status'] ?? 'PENDING').toString().toUpperCase();
    final respCode = (res['vnp_response_code'] ?? '').toString();
    if (status == 'PAID') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Thanh toán thành công. Đã kích hoạt ${res['plan_name'] ?? 'gói mới'}.'),
          backgroundColor: kForestGreen,
        ),
      );
    } else if (status == 'CANCELLED' || respCode == '24') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bạn đã hủy giao dịch thanh toán.'),
          backgroundColor: Colors.red,
        ),
      );
    } else if (status == 'FAILED') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Thanh toán chưa thành công. Vui lòng thử lại.'),
          backgroundColor: Colors.red,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đang xác nhận giao dịch từ VNPAY. Gói sẽ tự mở ngay khi hoàn tất.'),
          backgroundColor: kAmberAlert,
        ),
      );
    }
  }

  Future<void> _loadUserData() async {
    if (_loggedInUser == null) return;
    final zoneRes = await _service.fetchZones();
    final caretakers = _currentUser.role == UserRole.caretaker
        ? <UserProfile>[]
        : await _service.fetchCaretakers();
    final txs = _currentUser.role == UserRole.caretaker
        ? <SubscriptionTx>[]
        : await _service.fetchPaymentHistory();

    if (!mounted) return;
    setState(() {
      if (zoneRes.ok) _zones = zoneRes.zones;
      _caretakers = caretakers;
      _transactions = txs;
    });
    if (_isOnline) {
      _syncOfflineLogsQueue(showEmptyHint: false);
    }
  }

  Future<void> _refreshAccountAndPayments() async {
    final refreshed = await _service.fetchCurrentUser();
    final txs = await _service.fetchPaymentHistory();
    if (!mounted) return;
    setState(() {
      if (refreshed != null) _loggedInUser = refreshed;
      _transactions = txs;
    });
  }

  @override
  void dispose() {
    _zonesPollTimer?.cancel();
    _onlineSub?.cancel();
    _offlineSub?.cancel();
    _materialSearchCtrl.dispose();
    _loginUserCtrl.dispose();
    _loginPassCtrl.dispose();
    _regFullNameCtrl.dispose();
    _regUserCtrl.dispose();
    _regPhoneCtrl.dispose();
    _regPassCtrl.dispose();
    _regPassConfirmCtrl.dispose();
    _aiInputCtrl.dispose();
    _aiScrollCtrl.dispose();
    super.dispose();
  }

  void _openSourceUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      html.window.open(trimmed, '_blank');
    }
  }

  void _scrollChatToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_aiScrollCtrl.hasClients) {
        _aiScrollCtrl.animateTo(
          _aiScrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _resetAIChatForCurrentUser() {
    _aiMessages = [
      {
        'sender': 'ai',
        'refused': false,
        'answer':
            'Xin chào! Tôi hỗ trợ tra cứu nhanh độ ẩm đất tại các khu vườn của bạn và giá, quy cách vật tư đã kiểm duyệt kèm nguồn kiểm chứng.',
        'source_name': 'Dữ liệu vườn & kho vật tư Nông Trợ AI',
        'source_url': '',
        'verified_at': 'Thời gian thực',
      }
    ];
  }

  Future<void> _handleFormLogin() async {
    final username = _loginUserCtrl.text.trim();
    final password = _loginPassCtrl.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _authError = 'Vui lòng nhập đầy đủ tên đăng nhập và mật khẩu.');
      return;
    }
    setState(() {
      _authLoading = true;
      _authError = null;
    });
    final res = await _service.loginAccount(username: username, password: password);
    if (!mounted) return;
    if (res.user == null) {
      setState(() {
        _authLoading = false;
        _authError = res.error;
      });
      return;
    }
    _loginPassCtrl.clear();
    setState(() {
      _loggedInUser = res.user;
      _selectedNavIndex = 0;
      _authLoading = false;
      _authError = null;
      _resetAIChatForCurrentUser();
    });
    await _loadUserData();
  }

  Future<void> _handleFormRegister() async {
    final fullName = _regFullNameCtrl.text.trim();
    final username = _regUserCtrl.text.trim();
    final phone = _regPhoneCtrl.text.trim();
    final pass = _regPassCtrl.text;
    final confirm = _regPassConfirmCtrl.text;

    if (fullName.length < 2 || username.length < 4) {
      setState(() => _authError = 'Vui lòng nhập họ tên và tên đăng nhập tối thiểu 4 ký tự.');
      return;
    }
    if (pass.length < 6) {
      setState(() => _authError = 'Mật khẩu phải có ít nhất 6 ký tự.');
      return;
    }
    if (pass != confirm) {
      setState(() => _authError = 'Mật khẩu nhập lại chưa khớp.');
      return;
    }

    setState(() {
      _authLoading = true;
      _authError = null;
    });
    final res = await _service.registerAccount(
      username: username,
      fullName: fullName,
      phone: phone,
      password: pass,
      role: _regRole,
    );
    if (!mounted) return;
    if (res.user == null) {
      setState(() {
        _authLoading = false;
        _authError = res.error;
      });
      return;
    }
    _regPassCtrl.clear();
    _regPassConfirmCtrl.clear();
    setState(() {
      _loggedInUser = res.user;
      _selectedNavIndex = 0;
      _authLoading = false;
      _authError = null;
      _isRegisterMode = false;
      _resetAIChatForCurrentUser();
    });
    await _loadUserData();
  }

  void _logout() {
    _service.logout();
    setState(() {
      _loggedInUser = null;
      _zones = [];
      _caretakers = [];
      _transactions = [];
      _selectedNavIndex = 0;
      _authError = null;
      _resetAIChatForCurrentUser();
    });
  }

  List<FarmZone> get _visibleZones {
    if (_loggedInUser == null) return [];
    final list = _zones.where((z) => z.canAccess(_currentUser)).toList();
    list.sort((a, b) => a.id.compareTo(b.id));
    return list;
  }

  List<FieldLogEntry> get _visibleFieldLogs {
    final allowedIds = _visibleZones.map((z) => z.id).toSet();
    return _fieldLogs.where((l) => allowedIds.contains(l.zoneId)).toList();
  }

  List<AppNotification> _buildNotifications() {
    final items = <AppNotification>[];
    for (final z in _visibleZones) {
      if (!z.hasData) continue;
      if (z.isStale) {
        items.add(AppNotification(
          title: '${z.name}: ${z.statusLabel}',
          subtitle:
              'Cập nhật gần nhất: ${z.lastUpdatedLabel} (${z.sourceBadgeLabel}). Kiểm tra thiết bị hoặc nhập số đo mới.',
          isWarning: false,
          targetTabIndex: 0,
          zone: z,
        ));
      } else if (z.needsFieldCheck) {
        items.add(AppNotification(
          title: '${z.name}: ${z.statusLabel}',
          subtitle:
              'Độ ẩm đất ${z.moistureDisplay} (mức phù hợp ${z.moistureMin.toInt()}–${z.moistureMax.toInt()}%) • ${z.sourceBadgeLabel}.',
          isWarning: true,
          targetTabIndex: 0,
          zone: z,
        ));
      }
    }

    final pendingLogs = _visibleFieldLogs.where((l) => l.isPendingSync).length;
    if (pendingLogs > 0) {
      items.add(AppNotification(
        title: 'Có $pendingLogs báo cáo đang lưu tạm',
        subtitle: 'Báo cáo sẽ tự gửi khi thiết bị có sóng mạng ổn định.',
        isWarning: false,
        targetTabIndex: 1,
      ));
    }

    if (_currentUser.role != UserRole.caretaker) {
      final pendingTx = _transactions.where((t) => t.status == 'PENDING').length;
      if (pendingTx > 0) {
        items.add(AppNotification(
          title: 'Có $pendingTx giao dịch đang xác nhận',
          subtitle: 'Gói sử dụng sẽ tự mở khi VNPAY hoàn tất xác nhận.',
          isWarning: true,
          targetTabIndex: 4,
        ));
      }
    }
    return items;
  }

  List<NavigationDestination> _buildNavDestinations(bool isMobile) {
    final baseTabs = [
      const NavigationDestination(
        icon: Icon(Icons.sensors_outlined),
        selectedIcon: Icon(Icons.sensors, color: kForestGreen),
        label: 'Khu vườn',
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

    if (_currentUser.role == UserRole.caretaker) return baseTabs;

    return [
      ...baseTabs,
      const NavigationDestination(
        icon: Icon(Icons.psychology_outlined),
        selectedIcon: Icon(Icons.psychology, color: kForestGreen),
        label: 'Hỏi nhanh',
      ),
      NavigationDestination(
        icon: const Icon(Icons.workspace_premium_outlined),
        selectedIcon: const Icon(Icons.workspace_premium, color: kForestGreen),
        label: isMobile ? 'Gói dùng' : 'Gói sử dụng',
      ),
    ];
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
        final width = img.width ?? maxWidth;
        final height = img.height ?? maxWidth;
        final scale = width > maxWidth ? maxWidth / width : 1.0;
        final targetW = (width * scale).round();
        final targetH = (height * scale).round();
        final canvas = html.CanvasElement(width: targetW, height: targetH);
        canvas.context2D.drawImageScaled(img, 0, 0, targetW, targetH);
        completer.complete(canvas.toDataUrl('image/jpeg', 0.72));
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
      if (compressed != null) results.add(compressed);
    }
    return results;
  }

  Future<void> _syncOfflineLogsQueue({bool showEmptyHint = true}) async {
    if (_isSyncingLogs) return;
    final pending = _fieldLogs.where((l) => l.isPendingSync).toList();
    if (pending.isEmpty) {
      if (showEmptyHint && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tất cả nhật ký đều đã được gửi đầy đủ.'),
            backgroundColor: kForestGreen,
          ),
        );
      }
      return;
    }

    _isSyncingLogs = true;
    int syncedCount = 0;
    for (final log in pending) {
      final ok = await _service.syncSingleFieldLogToServer(log);
      if (ok) {
        log.isPendingSync = false;
        syncedCount++;
      }
    }
    _isSyncingLogs = false;
    _service.saveLocalFieldLogs(_fieldLogs);

    if (!mounted) return;
    setState(() {});
    if (syncedCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã gửi thành công $syncedCount báo cáo lưu tạm.'),
          backgroundColor: kForestGreen,
        ),
      );
    } else if (showEmptyHint) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chưa gửi được báo cáo. Dữ liệu vẫn được giữ an toàn trên máy.'),
          backgroundColor: kNeutralGrey,
        ),
      );
    }
  }

  void _openCreateZoneDialog() {
    final nameCtrl = TextEditingController();
    final cropCtrl = TextEditingController(text: 'Rau ăn quả VietGAP');
    final nodeCtrl = TextEditingController(text: 'NODE-${(_zones.length + 1).toString().padLeft(2, '0')}');
    String? errText;
    bool saving = false;
    final isMobile = MediaQuery.of(context).size.width < 600;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 40, vertical: 20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Row(
            children: [
              Icon(Icons.add_location_alt_outlined, color: kForestGreen),
              SizedBox(width: 8),
              Text('Thêm khu vườn mới', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Tên khu vườn *',
                      hintText: 'Ví dụ: Khu A – Nhà màng rau màu',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: cropCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Loại cây trồng',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nodeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Mã thiết bị cảm biến',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (errText != null) ...[
                    const SizedBox(height: 8),
                    Text(errText!, style: const TextStyle(color: Colors.red, fontSize: 12.5)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Hủy')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
              onPressed: saving
                  ? null
                  : () async {
                      if (nameCtrl.text.trim().length < 2) {
                        setModalState(() => errText = 'Vui lòng nhập tên khu vườn.');
                        return;
                      }
                      setModalState(() {
                        saving = true;
                        errText = null;
                      });
                      final res = await _service.createZone(
                        name: nameCtrl.text,
                        cropType: cropCtrl.text,
                        nodeId: nodeCtrl.text,
                      );
                      if (!mounted) return;
                      if (res.zone == null) {
                        setModalState(() {
                          saving = false;
                          errText = res.error;
                        });
                        return;
                      }
                      setState(() => _zones.add(res.zone!));
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Đã thêm khu vườn thành công.'),
                          backgroundColor: kForestGreen,
                        ),
                      );
                    },
              child: Text(saving ? 'Đang lưu...' : 'Tạo khu vườn'),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      Future.delayed(const Duration(milliseconds: 400), () {
        nameCtrl.dispose();
        cropCtrl.dispose();
        nodeCtrl.dispose();
      });
    });
  }

  void _openAccountProfileDialog() {
    final isMobile = MediaQuery.of(context).size.width < 600;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 40, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(Icons.account_circle, color: kForestGreen),
            SizedBox(width: 8),
            Text('Hồ sơ tài khoản', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildProfileRow('Họ và tên', _currentUser.fullName),
              _buildProfileRow('Tên tài khoản', _currentUser.username),
              if (_currentUser.phone.isNotEmpty) _buildProfileRow('Số điện thoại', _currentUser.phone),
              _buildProfileRow('Vai trò', _currentUser.roleLabel),
              if (_currentUser.role != UserRole.caretaker) ...[
                _buildProfileRow('Gói sử dụng', _currentUser.planDisplayName),
                _buildProfileRow('Hạn sử dụng', DateFormat('dd/MM/yyyy').format(_currentUser.trialEndAt)),
              ] else
                _buildProfileRow('Số khu đang phụ trách', '${_visibleZones.length} khu vườn'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Đóng')),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
            icon: const Icon(Icons.logout, size: 17),
            label: const Text('Đăng xuất'),
            onPressed: () {
              Navigator.pop(ctx);
              _logout();
            },
          ),
        ],
      ),
    );
  }

  void _openTransactionHistoryDialog() {
    final isMobile = MediaQuery.of(context).size.width < 600;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 40, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(Icons.receipt_long_outlined, color: kForestGreen),
            SizedBox(width: 8),
            Expanded(
              child: Text('Lịch sử giao dịch & hóa đơn', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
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
                if (_transactions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('Chưa có giao dịch thanh toán nào.', style: TextStyle(fontSize: 13.5, color: Colors.black54)),
                  )
                else
                  ..._transactions.map((tx) => _buildTransactionTile(tx)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await _refreshAccountAndPayments();
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) _openTransactionHistoryDialog();
            },
            child: const Text('Làm mới'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Đóng')),
        ],
      ),
    );
  }

  Widget _buildProfileRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11.5, color: Colors.black54)),
          Text(value, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  void _openNotificationsDialog() {
    final alerts = _buildNotifications();
    final isMobile = MediaQuery.of(context).size.width < 600;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 14 : 40, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(Icons.notifications_active_outlined, color: kForestGreen),
            SizedBox(width: 8),
            Text('Thông báo của bạn', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: alerts.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Không có cảnh báo mới. Các khu vườn đang hoạt động ổn định.',
                      style: TextStyle(fontSize: 13, color: Colors.black54)),
                )
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: alerts.map((item) {
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          item.isWarning ? Icons.warning_amber_rounded : Icons.info_outline,
                          color: item.isWarning ? kAmberAlert : kNeutralGrey,
                        ),
                        title: Text(item.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold)),
                        subtitle: Text(item.subtitle, style: const TextStyle(fontSize: 12)),
                        onTap: () {
                          Navigator.pop(ctx);
                          if (item.zone != null && item.zone!.needsFieldCheck) {
                            _openQuickFieldLogDialog(preselectedZone: item.zone);
                          } else if (item.targetTabIndex != null) {
                            final maxLen = _buildNavDestinations(isMobile).length;
                            if (item.targetTabIndex! < maxLen) {
                              setState(() => _selectedNavIndex = item.targetTabIndex!);
                            }
                          }
                        },
                      );
                    }).toList(),
                  ),
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Đóng')),
        ],
      ),
    );
  }

  void _openAssignCaretakerDialog(FarmZone zone) {
    final isMobile = MediaQuery.of(context).size.width < 600;
    bool saving = false;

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
                child: Text('Giao người phụ trách – ${zone.name}',
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: _caretakers.isEmpty
                ? const Text(
                    'Chưa có tài khoản Nhân công chăm sóc nào trong hệ thống. Nhờ nhân công đăng ký tài khoản với vai trò "Nhân công chăm sóc" trước.',
                    style: TextStyle(fontSize: 13, color: Colors.black54),
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Chọn nhân công được phép theo dõi độ ẩm và gửi nhật ký chăm sóc tại khu vườn này:',
                          style: TextStyle(fontSize: 13, color: Colors.black54),
                        ),
                        const SizedBox(height: 12),
                        ..._caretakers.map((ct) {
                          final isAssigned = zone.assignedCaretakerIds.contains(ct.id);
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            activeColor: kForestGreen,
                            value: isAssigned,
                            title: Text(ct.fullName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                            subtitle: Text(
                              ct.phone.isNotEmpty ? ct.phone : 'Được xem số liệu và gửi nhật ký',
                              style: const TextStyle(fontSize: 12),
                            ),
                            onChanged: saving
                                ? null
                                : (val) async {
                                    setModalState(() => saving = true);
                                    final errorMsg = await _service.assignCaretakerToZone(
                                      requester: _currentUser,
                                      zone: zone,
                                      caretakerId: ct.id,
                                      assign: val ?? false,
                                    );
                                    if (!mounted) return;
                                    setModalState(() => saving = false);
                                    setState(() {});
                                    if (errorMsg != null) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text(errorMsg), backgroundColor: Colors.red),
                                      );
                                    }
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
    if (visible.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bạn cần có ít nhất 1 khu vườn trước khi ghi nhật ký.'),
          backgroundColor: kAmberAlert,
        ),
      );
      return;
    }
    final isMobile = MediaQuery.of(context).size.width < 600;
    FarmZone selectedZone = preselectedZone ?? visible.first;
    final noteCtrl = TextEditingController(
      text: preselectedZone != null && preselectedZone.needsFieldCheck
          ? 'Đã kiểm tra thực tế tại ${preselectedZone.name}, điều chỉnh tưới bổ sung.'
          : '',
    );
    String? noteError;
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
                child: Text('Ghi Nhật Ký Vườn', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold)),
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
                  if (!_isOnline)
                    Container(
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Colors.grey[200],
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: kNeutralGrey),
                      ),
                      child: const Text(
                        'Thiết bị đang mất sóng: Ghi chú và ảnh sẽ tự lưu tạm trên máy và tự gửi khi có sóng.',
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
                        setModalState(() => selectedZone = visible.firstWhere((z) => z.id == val));
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.photo_library),
                    label: Text(
                      compressing
                          ? 'Đang xử lý ảnh...'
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
                        itemBuilder: (_, index) => Stack(
                          children: [
                            _buildImageThumbnail(selectedImages[index], width: 110, height: 100),
                            Positioned(
                              top: 4,
                              right: 4,
                              child: InkWell(
                                onTap: () => setModalState(() => selectedImages.removeAt(index)),
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                                  child: const Icon(Icons.close, size: 14, color: Colors.white),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 3,
                    onChanged: (_) {
                      if (noteError != null) setModalState(() => noteError = null);
                    },
                    decoration: InputDecoration(
                      labelText: 'Ghi chú tình trạng thực tế *',
                      errorText: noteError,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: kForestGreen,
                    value: confirmResolved,
                    onChanged: (v) => setModalState(() => confirmResolved = v ?? true),
                    title: const Text('Xác nhận đã kiểm tra vườn (Đóng cảnh báo)',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
              icon: const Icon(Icons.check_circle),
              label: const Text('Lưu báo cáo'),
              onPressed: () async {
                final cleanNote = noteCtrl.text.trim();
                if (cleanNote.isEmpty) {
                  setModalState(() => noteError = 'Vui lòng nhập ghi chú tình trạng thực tế.');
                  return;
                }
                final newEntry = FieldLogEntry(
                  id: 'LOG-${DateTime.now().millisecondsSinceEpoch}',
                  zoneId: selectedZone.id,
                  zoneName: selectedZone.name,
                  authorId: _currentUser.id,
                  authorName: _currentUser.fullName,
                  note: cleanNote,
                  imageDataUrls: StringList.from(selectedImages),
                  isConfirmed: confirmResolved,
                  createdAt: DateTime.now(),
                  isPendingSync: true,
                );
                setState(() {
                  _fieldLogs.insert(0, newEntry);
                  if (confirmResolved) selectedZone.isConfirmed = true;
                });
                _service.saveLocalFieldLogs(_fieldLogs);
                Navigator.pop(ctx);

                if (_isOnline) {
                  final ok = await _service.syncSingleFieldLogToServer(newEntry);
                  if (ok) {
                    newEntry.isPendingSync = false;
                    _service.saveLocalFieldLogs(_fieldLogs);
                    if (mounted) {
                      setState(() {});
                      final imgSuffix = selectedImages.isNotEmpty ? ' (${selectedImages.length} ảnh)' : '';
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Đã lưu thành công$imgSuffix.'), backgroundColor: kForestGreen),
                      );
                    }
                    return;
                  }
                }
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Đã lưu tạm trên máy, sẽ tự gửi khi có sóng.'),
                      backgroundColor: kNeutralGrey,
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      Future.delayed(const Duration(milliseconds: 400), noteCtrl.dispose);
    });
  }

  Widget _buildImageThumbnail(String imgSource, {required double width, required double height}) {
    Widget imgWidget;
    if (imgSource.startsWith('data:') && imgSource.contains(',')) {
      imgWidget = Image.memory(
        base64Decode(imgSource.split(',').last),
        width: width,
        height: height,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined, color: kNeutralGrey)),
      );
    } else {
      final url = imgSource.startsWith('http') ? imgSource : '$_backendBaseUrl$imgSource';
      imgWidget = Image.network(
        url,
        width: width,
        height: height,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined, color: kNeutralGrey)),
      );
    }

    return InkWell(
      onTap: () => _openImageViewer(imgSource),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFFF5F5F5),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey[300]!),
        ),
        child: ClipRRect(borderRadius: BorderRadius.circular(8), child: imgWidget),
      ),
    );
  }

  void _openImageViewer(String imgSource) {
    Widget broken() => const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image_outlined, size: 48, color: Colors.white70),
            SizedBox(height: 8),
            Text('Không tải được hình ảnh', style: TextStyle(color: Colors.white70)),
          ],
        );

    final Widget fullImg = (imgSource.startsWith('data:') && imgSource.contains(','))
        ? Image.memory(base64Decode(imgSource.split(',').last), fit: BoxFit.contain, errorBuilder: (_, __, ___) => broken())
        : Image.network(
            imgSource.startsWith('http') ? imgSource : '$_backendBaseUrl$imgSource',
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => broken(),
          );

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(14),
        backgroundColor: Colors.black87,
        child: Stack(
          children: [
            InteractiveViewer(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 600, maxWidth: 900),
                child: Padding(padding: const EdgeInsets.all(8), child: Center(child: fullImg)),
              ),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: IconButton(
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close, color: Colors.white),
              ),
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

    if (_checkingSession) {
      return const Scaffold(
        backgroundColor: Color(0xFFF4F8F4),
        body: Center(child: CircularProgressIndicator(color: kForestGreen)),
      );
    }

    if (_loggedInUser == null) return _buildAuthScreen(isMobile);

    final destinations = _buildNavDestinations(isMobile);
    final safeIndex = _selectedNavIndex.clamp(0, destinations.length - 1);
    final alertCount = _buildNotifications().length;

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
                if (!_isOnline) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Thiết bị đang mất sóng. Báo cáo mới sẽ tự lưu tạm trên máy.'),
                      backgroundColor: kNeutralGrey,
                    ),
                  );
                } else {
                  await _syncOfflineLogsQueue(showEmptyHint: true);
                }
              },
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 10, vertical: 5),
                decoration: BoxDecoration(
                  color: _isOnline ? Colors.white.withValues(alpha: 0.18) : kNeutralGrey,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_isOnline ? Icons.signal_cellular_alt : Icons.signal_cellular_off, size: 15),
                    const SizedBox(width: 4),
                    Text(
                      _headerConnectionLabel(isMobile),
                      style: TextStyle(fontSize: isMobile ? 10.5 : 12, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Thông báo',
            onPressed: _openNotificationsDialog,
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.notifications_outlined, size: 22),
                if (alertCount > 0)
                  Positioned(
                    right: -4,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(color: kAmberAlert, shape: BoxShape.circle),
                      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                      child: Text(
                        '$alertCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Tài khoản',
            onSelected: (value) {
              if (value == 'profile') {
                _openAccountProfileDialog();
              } else if (value == 'tx' && _currentUser.role != UserRole.caretaker) {
                _openTransactionHistoryDialog();
              } else if (value == 'logout') {
                _logout();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                enabled: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_currentUser.fullName,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87)),
                    Text(_currentUser.roleLabel, style: const TextStyle(fontSize: 11.5, color: kForestGreen)),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                value: 'profile',
                child: Row(children: [
                  Icon(Icons.person_outline, size: 18, color: Colors.black87),
                  SizedBox(width: 8),
                  Text('Hồ sơ tài khoản'),
                ]),
              ),
              if (_currentUser.role != UserRole.caretaker)
                const PopupMenuItem<String>(
                  value: 'tx',
                  child: Row(children: [
                    Icon(Icons.receipt_long_outlined, size: 18, color: Colors.black87),
                    SizedBox(width: 8),
                    Text('Lịch sử giao dịch'),
                  ]),
                ),
              const PopupMenuItem<String>(
                value: 'logout',
                child: Row(children: [
                  Icon(Icons.logout, size: 18, color: Colors.red),
                  SizedBox(width: 8),
                  Text('Đăng xuất', style: TextStyle(color: Colors.red)),
                ]),
              ),
            ],
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: isMobile ? 6 : 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.account_circle, size: isMobile ? 20 : 22),
                  const SizedBox(width: 4),
                  Text(_currentUser.shortRoleLabel(isMobile),
                      style: TextStyle(fontSize: isMobile ? 11.5 : 12.5, fontWeight: FontWeight.bold)),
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
              selectedIndex: safeIndex,
              onDestinationSelected: (idx) => setState(() => _selectedNavIndex = idx),
              labelType: NavigationRailLabelType.all,
              selectedIconTheme: const IconThemeData(color: kForestGreen),
              selectedLabelTextStyle: const TextStyle(color: kForestGreen, fontWeight: FontWeight.bold),
              destinations: destinations
                  .map((d) => NavigationRailDestination(icon: d.icon, selectedIcon: d.selectedIcon, label: Text(d.label)))
                  .toList(),
            ),
          Expanded(
            child: IndexedStack(
              index: safeIndex,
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
              selectedIndex: safeIndex,
              onDestinationSelected: (idx) => setState(() => _selectedNavIndex = idx),
              destinations: destinations,
            ),
    );
  }

  Widget _buildAuthScreen(bool isMobile) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F8F4),
      body: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(isMobile ? 16 : 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Card(
              elevation: 3,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: EdgeInsets.all(isMobile ? 20 : 26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.eco, size: 42, color: kForestGreen),
                    const SizedBox(height: 8),
                    const Text(
                      'Nông Trợ AI',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: kForestGreen),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _isRegisterMode
                          ? 'Tạo tài khoản mới để quản lý khu vườn của bạn'
                          : 'Theo dõi độ ẩm vườn, ghi nhật ký & tra cứu vật tư',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, color: Colors.black54),
                    ),
                    const SizedBox(height: 20),
                    if (_isRegisterMode) ...[
                      TextField(
                        controller: _regFullNameCtrl,
                        decoration: InputDecoration(
                          labelText: 'Họ và tên *',
                          prefixIcon: const Icon(Icons.badge_outlined),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _regUserCtrl,
                        decoration: InputDecoration(
                          labelText: 'Tên đăng nhập *',
                          hintText: 'Chữ thường không dấu, số (tối thiểu 4 ký tự)',
                          prefixIcon: const Icon(Icons.person_outline),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _regPhoneCtrl,
                        keyboardType: TextInputType.phone,
                        decoration: InputDecoration(
                          labelText: 'Số điện thoại',
                          prefixIcon: const Icon(Icons.phone_outlined),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<UserRole>(
                        initialValue: _regRole,
                        decoration: InputDecoration(
                          labelText: 'Vai trò sử dụng',
                          prefixIcon: const Icon(Icons.groups_outlined),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        items: const [
                          DropdownMenuItem(value: UserRole.farmer, child: Text('Chủ nông hộ')),
                          DropdownMenuItem(value: UserRole.caretaker, child: Text('Nhân công chăm sóc')),
                          DropdownMenuItem(value: UserRole.coopManager, child: Text('Quản lý Hợp tác xã')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _regRole = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _regPassCtrl,
                        obscureText: _hidePass,
                        decoration: InputDecoration(
                          labelText: 'Mật khẩu *',
                          hintText: 'Tối thiểu 6 ký tự',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            icon: Icon(_hidePass ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                            onPressed: () => setState(() => _hidePass = !_hidePass),
                          ),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _regPassConfirmCtrl,
                        obscureText: _hidePass,
                        onSubmitted: (_) => _handleFormRegister(),
                        decoration: InputDecoration(
                          labelText: 'Nhập lại mật khẩu *',
                          prefixIcon: const Icon(Icons.lock_reset_outlined),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ] else ...[
                      TextField(
                        controller: _loginUserCtrl,
                        decoration: InputDecoration(
                          labelText: 'Tên đăng nhập',
                          prefixIcon: const Icon(Icons.person_outline),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _loginPassCtrl,
                        obscureText: _hidePass,
                        onSubmitted: (_) => _handleFormLogin(),
                        decoration: InputDecoration(
                          labelText: 'Mật khẩu',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            tooltip: _hidePass ? 'Hiện mật khẩu' : 'Ẩn mật khẩu',
                            icon: Icon(_hidePass ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                            onPressed: () => setState(() => _hidePass = !_hidePass),
                          ),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ],
                    if (_authError != null) ...[
                      const SizedBox(height: 10),
                      Text(_authError!, style: const TextStyle(color: Colors.red, fontSize: 12.5)),
                    ],
                    const SizedBox(height: 14),
                    SizedBox(
                      height: 46,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: kForestGreen,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _authLoading
                            ? null
                            : (_isRegisterMode ? _handleFormRegister : _handleFormLogin),
                        child: _authLoading
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                              )
                            : Text(
                                _isRegisterMode ? 'Tạo tài khoản' : 'Đăng nhập',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                              ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Center(
                      child: TextButton(
                        onPressed: _authLoading
                            ? null
                            : () => setState(() {
                                  _isRegisterMode = !_isRegisterMode;
                                  _authError = null;
                                }),
                        child: Text(
                          _isRegisterMode ? 'Đã có tài khoản? Đăng nhập' : 'Chưa có tài khoản? Đăng ký',
                          style: const TextStyle(fontSize: 13, color: kForestGreen, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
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
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Xin chào, ${_currentUser.fullName}',
                                  style: TextStyle(fontSize: isMobile ? 15 : 16, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 2),
                              Text(
                                _currentUser.role == UserRole.caretaker
                                    ? 'Vai trò: ${_currentUser.roleLabel}'
                                    : 'Vai trò: ${_currentUser.roleLabel} • ${_currentUser.planDisplayName}',
                                style: const TextStyle(fontSize: 12.5, color: Colors.black54),
                              ),
                            ],
                          ),
                          if (canManageCaretakers)
                            OutlinedButton.icon(
                              icon: const Icon(Icons.add, size: 17),
                              label: const Text('Thêm khu vườn', style: TextStyle(fontSize: 12.5)),
                              onPressed: _openCreateZoneDialog,
                            ),
                        ],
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
                            label: '$staleCount khu mất tín hiệu / cũ',
                            bgColor: kNeutralGrey.withValues(alpha: 0.14),
                            fgColor: kNeutralGrey,
                          ),
                          _buildStatusChip(
                            icon: Icons.sensors_off,
                            label: '${zones.where((z) => !z.hasData).length} chưa gắn cảm biến',
                            bgColor: Colors.blueGrey.withValues(alpha: 0.12),
                            fgColor: Colors.blueGrey[700]!,
                          ),
                          _buildStatusChip(
                            icon: Icons.grid_view_rounded,
                            label: 'Đang theo dõi ${zones.length} khu vườn',
                            bgColor: kForestGreen.withValues(alpha: 0.1),
                            fgColor: kForestGreen,
                          ),
                        ],
                      ),
                      if (canManageCaretakers) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.grey[100],
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.black12),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.science_outlined, size: 18, color: Color(0xFF1565C0)),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'Chế độ dữ liệu mẫu (Demo) — dùng khi chưa lắp cảm biến thật',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ),
                              Switch(
                                value: _currentUser.demoMode,
                                activeThumbColor: const Color(0xFF1565C0),
                                onChanged: _isTogglingDemo ? null : (v) => _handleToggleDemoMode(v),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (_currentUser.demoMode || zones.any((z) => z.isSimulatedData)) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE3F2FD),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF90CAF9)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.info_outline, size: 18, color: Color(0xFF1565C0)),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'Đang xem số liệu mô phỏng — không phải số đo cảm biến thật ngoài vườn.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF0D47A1),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (canManageCaretakers && _currentUser.demoMode)
                                TextButton(
                                  onPressed: _isTogglingDemo ? null : () => _handleToggleDemoMode(false),
                                  child: const Text('Tắt Demo', style: TextStyle(fontSize: 12)),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (zones.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        const Icon(Icons.yard_outlined, size: 42, color: kNeutralGrey),
                        const SizedBox(height: 8),
                        Text(
                          canManageCaretakers
                              ? 'Chưa có khu vườn nào được tạo.'
                              : 'Tài khoản chưa được giao phụ trách khu vườn nào.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          canManageCaretakers
                              ? 'Bấm nút bên dưới để thêm khu vườn đầu tiên và gắn mã cảm biến.'
                              : 'Vui lòng liên hệ Chủ nông hộ hoặc Quản lý Hợp tác xã để được giao khu vườn chăm sóc.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 13, color: Colors.black54),
                        ),
                        if (canManageCaretakers) ...[
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
                            icon: const Icon(Icons.add),
                            label: const Text('Thêm khu vườn đầu tiên'),
                            onPressed: _openCreateZoneDialog,
                          ),
                        ],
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
                    mainAxisExtent: canManageCaretakers ? 292 : 252,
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
    final Color statusColor = z.isStale ? kNeutralGrey : (z.needsFieldCheck ? kAmberAlert : kForestGreen);
    final assignedNames = _caretakers
        .where((u) => z.assignedCaretakerIds.contains(u.id))
        .map((u) => u.fullName.trim())
        .join(', ');

    return Card(
      elevation: 2,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: _zoneStatusColor(z).withValues(alpha: 0.6), width: 1.5),
      ),
      child: Padding(
        padding: EdgeInsets.all(isMobile ? 12 : 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: _zoneStatusColor(z), borderRadius: BorderRadius.circular(20)),
                    child: Text(z.statusLabel.toUpperCase(),
                        style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.bold)),
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (z.hasData) _buildSourceBadge(z),
                      if (z.hasData && z.batteryPct != null)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              z.batteryPct! <= 20 ? Icons.battery_alert : Icons.battery_std,
                              size: 13.5,
                              color: z.batteryPct! <= 20 ? kAmberAlert : Colors.black54,
                            ),
                            Text('${z.batteryPct}%',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.black54)),
                          ],
                        ),
                      Text(z.lastUpdatedLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: (!z.hasData || z.isStale) ? kNeutralGrey : Colors.black54,
                          )),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(z.name,
                style: TextStyle(fontSize: isMobile ? 15 : 16, fontWeight: FontWeight.bold),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text(
              'Cây trồng: ${z.cropType} • Mã: ${z.nodeId}${z.isDevicePaired ? " • Đã ghép token" : ""}',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (canManageCaretakers) ...[
              const SizedBox(height: 4),
              Text(
                'Phụ trách: ${assignedNames.isEmpty ? "Chưa giao người phụ trách" : assignedNames}',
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
                    value: z.moistureDisplay,
                    color: _zoneStatusColor(z),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildMetricBox(
                    label: isMobile ? 'Nhiệt độ' : 'Nhiệt độ không khí',
                    value: z.tempDisplay,
                    color: z.hasData ? Colors.black87 : kNeutralGrey,
                  ),
                ),
              ],
            ),
            if (isWideScreen) const Spacer() else const SizedBox(height: 12),
            if (isMobile)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: z.needsFieldCheck ? kAmberAlert : kForestGreen,
                      foregroundColor: Colors.white,
                    ),
                    icon: Icon(z.needsFieldCheck ? Icons.fact_check : Icons.add_a_photo, size: 17),
                    label: Text(z.needsFieldCheck ? 'Xác nhận & Ghi nhật ký' : 'Ghi nhật ký vườn',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    onPressed: () => _openQuickFieldLogDialog(preselectedZone: z),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.edit_note, size: 17),
                        label: const Text('Nhập tay', style: TextStyle(fontSize: 12.5)),
                        onPressed: () => _openManualReadingDialog(z),
                      ),
                      if (canManageCaretakers) ...[
                        OutlinedButton.icon(
                          icon: const Icon(Icons.sensors, size: 16),
                          label: const Text('Cảm biến', style: TextStyle(fontSize: 12.5)),
                          onPressed: () => _openDevicePairDialog(z),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.person_add_alt_1, size: 16),
                          label: const Text('Giao việc', style: TextStyle(fontSize: 12.5)),
                          onPressed: () => _openAssignCaretakerDialog(z),
                        ),
                      ],
                    ],
                  ),
                ],
              )
            else
              Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: z.needsFieldCheck ? kAmberAlert : kForestGreen,
                            foregroundColor: Colors.white,
                          ),
                          icon: Icon(z.needsFieldCheck ? Icons.fact_check : Icons.add_a_photo, size: 17),
                          label: Text(z.needsFieldCheck ? 'Xác nhận & Ghi nhật ký' : 'Ghi nhật ký',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                          onPressed: () => _openQuickFieldLogDialog(preselectedZone: z),
                        ),
                      ),
                      if (canManageCaretakers) ...[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.person_add_alt_1, size: 17),
                          label: const Text('Giao việc', style: TextStyle(fontSize: 12.5)),
                          onPressed: () => _openAssignCaretakerDialog(z),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.edit_note, size: 17),
                          label: const Text('Nhập số đo tay', style: TextStyle(fontSize: 12)),
                          onPressed: () => _openManualReadingDialog(z),
                        ),
                      ),
                      if (canManageCaretakers) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.sensors, size: 16),
                            label: Text(
                              z.isDevicePaired ? 'Cảm biến (Đã ghép)' : 'Ghép cảm biến',
                              style: const TextStyle(fontSize: 12),
                              overflow: TextOverflow.ellipsis,
                            ),
                            onPressed: () => _openDevicePairDialog(z),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  void _startZonesPolling() {
    _zonesPollTimer?.cancel();
    _zonesPollTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _pollZonesIfNeeded(),
    );
  }

  Future<void> _pollZonesIfNeeded() async {
    if (!mounted ||
        _loggedInUser == null ||
        _selectedNavIndex != 0 ||
        _isPollingZones ||
        _isTogglingDemo) {
      return;
    }
    _isPollingZones = true;
    try {
      final res = await _service.fetchZones();
      if (!mounted || !res.ok) return;
      res.zones.sort((a, b) => a.id.compareTo(b.id));
      setState(() {
        _zones
          ..clear()
          ..addAll(res.zones);
      });
    } finally {
      _isPollingZones = false;
    }
  }
  Future<void> _reloadZonesOnly() async {
    final res = await _service.fetchZones();
    if (res.ok && mounted) {
      res.zones.sort((a, b) => a.id.compareTo(b.id));
      setState(() {
        _zones
          ..clear()
          ..addAll(res.zones);
      });
    }
  }

  Color _zoneStatusColor(FarmZone z) {
    if (!z.hasData) return Colors.blueGrey;
    if (z.isStale) return kNeutralGrey;
    if (z.needsFieldCheck) return kAmberAlert;
    return kForestGreen;
  }

  Color _zoneSourceColor(FarmZone z) {
    switch (z.sourceType) {
      case 'iot_device':
        return const Color(0xFF2E7D32);
      case 'simulator':
        return const Color(0xFF1565C0);
      case 'manual_input':
        return const Color(0xFF6A1B9A);
      default:
        return Colors.blueGrey;
    }
  }

  String _headerConnectionLabel(bool isMobile) {
    if (!_isOnline) return isMobile ? 'Mất mạng' : 'Mất kết nối máy chủ';
    final zones = _visibleZones;
    final realOnline = zones.where((z) => z.isRealSensorData && !z.isStale).length;
    final simOnline = zones.where((z) => z.isSimulatedData && !z.isStale).length;
    if (isMobile) {
      return 'OK • ${realOnline + simOnline}/${zones.length}';
    }
    if (realOnline > 0) {
      return 'Máy chủ trực tuyến • $realOnline/${zones.length} cảm biến';
    }
    if (simOnline > 0) {
      return 'Máy chủ trực tuyến • $simOnline/${zones.length} mô phỏng';
    }
    return 'Máy chủ trực tuyến • 0/${zones.length} cảm biến';
  }

  Widget _buildSourceBadge(FarmZone z) {
    final color = _zoneSourceColor(z);
    IconData icon;
    switch (z.sourceType) {
      case 'iot_device':
        icon = Icons.sensors;
        break;
      case 'simulator':
        icon = Icons.science_outlined;
        break;
      case 'manual_input':
        icon = Icons.edit_note;
        break;
      default:
        icon = Icons.sensors_off;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 3),
          Text(
            z.sourceBadgeLabel,
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: color),
          ),
        ],
      ),
    );
  }

  Future<void> _handleToggleDemoMode(bool enabled) async {
    setState(() => _isTogglingDemo = true);
    final res = await _service.toggleDemoMode(enabled: enabled);
    if (!mounted) return;
    if (res.error != null) {
      setState(() => _isTogglingDemo = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.error!), backgroundColor: kAmberAlert),
      );
      return;
    }
    _loggedInUser?.demoMode = res.demoMode ?? enabled;
    await _reloadZonesOnly();
    if (!mounted) return;
    setState(() => _isTogglingDemo = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          (res.demoMode ?? enabled)
              ? 'Đã bật số liệu mô phỏng cho các khu chưa gắn cảm biến thật.'
              : 'Đã tắt dữ liệu mẫu — các khu chưa gắn cảm biến trở về --% / --°C.',
        ),
        backgroundColor: kForestGreen,
      ),
    );
  }

  void _openManualReadingDialog(FarmZone z) {
    final moistureCtrl = TextEditingController(
      text: z.hasData ? z.soilMoisture.toStringAsFixed(1) : '',
    );
    final tempCtrl = TextEditingController(
      text: z.hasData ? z.temp.toStringAsFixed(1) : '',
    );
    final noteCtrl = TextEditingController();
    String? errText;
    bool saving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Nhập số đo tay • ${z.name}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Số liệu nhập tay được gắn nhãn "Nhập tay" minh bạch và tự báo cũ sau 24 giờ.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: moistureCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Độ ẩm đất (%) *',
                    hintText: 'Ví dụ: 65.5',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: tempCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Nhiệt độ không khí (°C, tùy chọn)',
                    hintText: 'Ví dụ: 29.0',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Ghi chú kiểm tra',
                    hintText: 'Ví dụ: Đo bằng bút đo ẩm cầm tay tại luống 2',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (errText != null) ...[
                  const SizedBox(height: 8),
                  Text(errText!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Hủy'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
              icon: const Icon(Icons.save, size: 16),
              label: Text(saving ? 'Đang lưu...' : 'Lưu số đo'),
              onPressed: saving
                  ? null
                  : () async {
                      final m = double.tryParse(moistureCtrl.text.trim().replaceAll(',', '.'));
                      if (m == null || m < 0 || m > 100) {
                        setDlg(() => errText = 'Vui lòng nhập độ ẩm đất hợp lệ (0–100%).');
                        return;
                      }
                      double? t;
                      final rawT = tempCtrl.text.trim().replaceAll(',', '.');
                      if (rawT.isNotEmpty) {
                        t = double.tryParse(rawT);
                        if (t == null || t < -20 || t > 80) {
                          setDlg(() => errText = 'Nhiệt độ không hợp lệ (-20 đến 80°C).');
                          return;
                        }
                      }
                      setDlg(() {
                        saving = true;
                        errText = null;
                      });
                      final err = await _service.recordManualReading(
                        zoneId: z.id,
                        soilMoisture: m,
                        temp: t,
                        note: noteCtrl.text,
                      );
                      if (!ctx.mounted) return;
                      if (err != null) {
                        setDlg(() {
                          saving = false;
                          errText = err;
                        });
                        return;
                      }
                      Navigator.of(ctx).pop();
                      await _reloadZonesOnly();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Đã lưu số đo nhập tay cho khu vườn.'),
                            backgroundColor: kForestGreen,
                          ),
                        );
                      }
                    },
            ),
          ],
        ),
      ),
    );
  }

  void _openDevicePairDialog(FarmZone z) {
    final nodeCtrl = TextEditingController(text: z.nodeId);
    String? issuedToken;
    String? errText;
    bool busy = false;
    bool isPaired = z.isDevicePaired;
    String? prefix = z.deviceTokenPrefix;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Ghép nối cảm biến IoT • ${z.name}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Zone ID: ${z.id} • Endpoint: POST /api/v1/telemetry',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black87)),
                const SizedBox(height: 6),
                Text(
                  isPaired
                      ? 'Trạng thái: Đã ghép nối token (${prefix ?? "ntdev_***"}…)'
                      : 'Trạng thái: Chưa cấp token thiết bị riêng.',
                  style: TextStyle(fontSize: 12, color: isPaired ? kForestGreen : Colors.blueGrey),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nodeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Mã thiết bị (node_id)',
                    hintText: 'Ví dụ: NODE-01',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Mô hình mạch gợi ý: ESP32 + cảm biến độ ẩm đất điện dung (GPIO 34) + DHT22/AHT20 (GPIO 15), gửi header X-Device-Token định kỳ.',
                  style: TextStyle(fontSize: 11.5, color: Colors.black54),
                ),
                if (issuedToken != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF8E1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFFE082)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Token chỉ hiện 1 lần — sao chép để nạp vào ESP32 / Wokwi / simulate_iot.py:',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFFE65100)),
                        ),
                        const SizedBox(height: 6),
                        SelectableText(
                          issuedToken!,
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        TextButton.icon(
                          icon: const Icon(Icons.copy, size: 15),
                          label: const Text('Sao chép token', style: TextStyle(fontSize: 12)),
                          onPressed: () {
                            final t = issuedToken!;
                            Clipboard.setData(ClipboardData(text: t)).then((_) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Đã sao chép device token.')),
                                );
                              }
                            }).catchError((_) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Trình duyệt chặn clipboard — hãy bôi đen và copy thủ công.')),
                                );
                              }
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                ],
                if (errText != null) ...[
                  const SizedBox(height: 8),
                  Text(errText!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            if (isPaired)
              TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        setDlg(() {
                          busy = true;
                          errText = null;
                        });
                        final err = await _service.unpairDeviceToken(zoneId: z.id);
                        if (!ctx.mounted) return;
                        if (err != null) {
                          setDlg(() {
                            busy = false;
                            errText = err;
                          });
                          return;
                        }
                        setDlg(() {
                          busy = false;
                          isPaired = false;
                          prefix = null;
                          issuedToken = null;
                        });
                        await _reloadZonesOnly();
                      },
                child: const Text('Hủy ghép nối', style: TextStyle(color: Colors.red)),
              ),
            TextButton(
              onPressed: busy ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Đóng'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
              icon: const Icon(Icons.vpn_key, size: 16),
              label: Text(isPaired ? 'Cấp token mới' : 'Cấp token'),
              onPressed: busy
                  ? null
                  : () async {
                      setDlg(() {
                        busy = true;
                        errText = null;
                      });
                      final res = await _service.pairDeviceToken(
                        zoneId: z.id,
                        nodeId: nodeCtrl.text,
                      );
                      if (!ctx.mounted) return;
                      if (res.error != null || res.data == null) {
                        setDlg(() {
                          busy = false;
                          errText = res.error ?? 'Không cấp được token.';
                        });
                        return;
                      }
                      setDlg(() {
                        busy = false;
                        isPaired = true;
                        issuedToken = res.data!['device_token']?.toString();
                        prefix = res.data!['device_token_prefix']?.toString();
                      });
                      await _reloadZonesOnly();
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusChip({required IconData icon, required String label, required Color bgColor, required Color fgColor}) {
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
      decoration: BoxDecoration(color: Colors.grey[100], borderRadius: BorderRadius.circular(8)),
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
    final logs = _visibleFieldLogs;
    final pendingCount = logs.where((l) => l.isPendingSync).length;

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
                  Text('Nhật Ký Vườn & Hình Ảnh', style: TextStyle(fontSize: isMobile ? 15.5 : 17, fontWeight: FontWeight.bold)),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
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
                        child: Text('Có $pendingCount báo cáo đang lưu tạm trên máy, sẽ tự gửi khi có sóng.',
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
                      if (_isOnline) ...[
                        const SizedBox(width: 8),
                        TextButton(onPressed: () => _syncOfflineLogsQueue(showEmptyHint: true), child: const Text('Gửi lại')),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (logs.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Chưa có nhật ký nào cho các khu vườn bạn phụ trách.',
                        textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: Colors.black54)),
                  ),
                )
              else
                ...logs.map((log) => Card(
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
                                Expanded(child: Text(log.zoneName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5))),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: log.isPendingSync ? kNeutralGrey : kForestGreen,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(log.isPendingSync ? 'Đã lưu tạm' : 'Đã lưu thành công',
                                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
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
                                  itemBuilder: (_, idx) => _buildImageThumbnail(
                                    log.imageDataUrls[idx],
                                    height: isMobile ? 130 : 150,
                                    width: isMobile ? 175 : 210,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    )),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMaterialCatalogTab(bool isMobile) {
    final specs = <String>{
      'Tất cả quy cách',
      'Bao 25kg',
      'Gói 20g',
      'Gói 10g',
      'Gói 1kg',
      'Chai 500ml',
      ..._materials.map((m) => m.specUnit),
    }.toList();
    final effectiveSpec = specs.contains(_selectedSpecFilter) ? _selectedSpecFilter : 'Tất cả quy cách';

    final filtered = _materials.where((m) {
      final keyword = _materialSearch.toLowerCase().trim();
      final matchSearch = keyword.isEmpty ||
          m.name.toLowerCase().contains(keyword) ||
          m.usageGuide.toLowerCase().contains(keyword);
      final matchSpec = effectiveSpec == 'Tất cả quy cách' || m.specUnit == effectiveSpec;
      return matchSearch && matchSpec;
    }).toList();

    final compareItems = _materials.where((m) => _selectedCompareIds.contains(m.id)).toList();

    final searchField = TextField(
      controller: _materialSearchCtrl,
      decoration: InputDecoration(
        hintText: 'Tìm phân bón, hạt giống, công dụng...',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _materialSearch.isNotEmpty
            ? IconButton(
                tooltip: 'Xóa từ khóa',
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _materialSearchCtrl.clear();
                  setState(() => _materialSearch = '');
                },
              )
            : null,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
      onChanged: (v) => setState(() => _materialSearch = v),
    );

    final specDropdown = DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: effectiveSpec,
      decoration: InputDecoration(
        labelText: 'Lọc quy cách',
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
      items: specs.map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))).toList(),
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
                  Text('Kho Vật Tư Nông Nghiệp & So Sánh',
                      style: TextStyle(fontSize: isMobile ? 15.5 : 17, fontWeight: FontWeight.bold)),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: kForestGreen.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                    child: Text('${_materials.length} vật tư đã xác minh nguồn',
                        style: const TextStyle(color: kForestGreen, fontWeight: FontWeight.bold, fontSize: 11.5)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text('Tổng hợp từ danh mục vật tư nông nghiệp được phép lưu hành và bảng giá công bố của nhà sản xuất.',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
              const SizedBox(height: 12),
              if (isMobile)
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [searchField, const SizedBox(height: 10), specDropdown])
              else
                Row(children: [Expanded(flex: 2, child: searchField), const SizedBox(width: 10), Expanded(child: specDropdown)]),
              const SizedBox(height: 12),
              if (compareItems.length == 1)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8F5E9),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: kForestGreen.withValues(alpha: 0.45)),
                  ),
                  child: Text('Đã chọn "${compareItems.first.name}". Chọn thêm 1 sản phẩm nữa để so sánh song song.',
                      style: const TextStyle(fontSize: 12.5, color: kForestGreen, fontWeight: FontWeight.w600)),
                ),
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
                            const Text('SO SÁNH SONG SONG 2 VẬT TƯ',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: kForestGreen)),
                            if (compareItems[0].specUnit != compareItems[1].specUnit)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: kAmberAlert, borderRadius: BorderRadius.circular(6)),
                                child: Text(
                                  'Khác đơn vị (${compareItems[0].specUnit} vs ${compareItems[1].specUnit}) — lưu ý khi so giá',
                                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ),
                          ],
                        ),
                        if (isMobile) ...[
                          const SizedBox(height: 4),
                          const Text('← Vuốt ngang bảng để xem đầy đủ thông số →',
                              style: TextStyle(fontSize: 11, color: Colors.black54, fontStyle: FontStyle.italic)),
                        ],
                        const SizedBox(height: 6),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columnSpacing: isMobile ? 16 : 24,
                            headingRowHeight: 40,
                            dataRowMinHeight: 48,
                            dataRowMaxHeight: double.infinity,
                            columns: [
                              const DataColumn(label: Text('Tiêu chí', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: SizedBox(width: isMobile ? 150 : 210, child: Text(compareItems[0].name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)))),
                              DataColumn(label: SizedBox(width: isMobile ? 150 : 210, child: Text(compareItems[1].name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)))),
                            ],
                            rows: [
                              DataRow(cells: [const DataCell(Text('Quy cách')), DataCell(_buildSpecBadge(compareItems[0].specUnit)), DataCell(_buildSpecBadge(compareItems[1].specUnit))]),
                              DataRow(cells: [
                                const DataCell(Text('Đơn giá')),
                                DataCell(Text(compareItems[0].refPrice != null ? '${_currencyFmt.format(compareItems[0].refPrice)}đ' : 'Chưa công bố', style: const TextStyle(fontWeight: FontWeight.bold))),
                                DataCell(Text(compareItems[1].refPrice != null ? '${_currencyFmt.format(compareItems[1].refPrice)}đ' : 'Chưa công bố', style: const TextStyle(fontWeight: FontWeight.bold))),
                              ]),
                              DataRow(cells: [
                                const DataCell(Text('Thành phần')),
                                DataCell(Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: SizedBox(width: isMobile ? 155 : 220, child: Text(compareItems[0].composition, style: const TextStyle(fontSize: 12))))),
                                DataCell(Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: SizedBox(width: isMobile ? 155 : 220, child: Text(compareItems[1].composition, style: const TextStyle(fontSize: 12))))),
                              ]),
                              DataRow(cells: [
                                const DataCell(Text('Nguồn gốc')),
                                DataCell(_buildSourceCell(compareItems[0], isMobile ? 155 : 220)),
                                DataCell(_buildSourceCell(compareItems[1], isMobile ? 155 : 220)),
                              ]),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              if (filtered.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        const Icon(Icons.search_off, size: 38, color: kNeutralGrey),
                        const SizedBox(height: 8),
                        const Text('Không tìm thấy vật tư phù hợp với từ khóa hoặc quy cách đã chọn.',
                            textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, color: Colors.black54)),
                        const SizedBox(height: 10),
                        OutlinedButton(
                          onPressed: () {
                            _materialSearchCtrl.clear();
                            setState(() {
                              _materialSearch = '';
                              _selectedSpecFilter = 'Tất cả quy cách';
                            });
                          },
                          child: const Text('Xóa bộ lọc'),
                        ),
                      ],
                    ),
                  ),
                )
              else
                ...filtered.map((m) {
                  final isSelected = _selectedCompareIds.contains(m.id);
                  final compareBtn = OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: isSelected ? kForestGreen : Colors.white,
                      foregroundColor: isSelected ? Colors.white : kForestGreen,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    icon: Icon(isSelected ? Icons.check_box : Icons.check_box_outline_blank, size: 17),
                    label: Text(isSelected ? 'Đang so sánh' : 'So sánh', style: const TextStyle(fontSize: 12.5)),
                    onPressed: () {
                      setState(() {
                        if (isSelected) {
                          _selectedCompareIds.remove(m.id);
                        } else {
                          if (_selectedCompareIds.length >= 2) _selectedCompareIds.remove(_selectedCompareIds.first);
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
                                            ? Text('${_currencyFmt.format(m.refPrice)}đ',
                                                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: Colors.redAccent))
                                            : Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                decoration: BoxDecoration(color: kNeutralGrey, borderRadius: BorderRadius.circular(6)),
                                                child: const Text('Giá chưa công bố',
                                                    style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.bold)),
                                              ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              if (!isMobile) ...[const SizedBox(width: 8), compareBtn],
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text('• Thành phần: ${m.composition}', style: const TextStyle(fontSize: 13)),
                          Text('• Công dụng: ${m.usageGuide}', style: const TextStyle(fontSize: 13)),
                          const Divider(height: 16),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('Nguồn gốc: ${m.sourceName} • Xác minh ngày: ${m.verifiedAt}',
                                  style: const TextStyle(fontSize: 12, color: kForestGreen, fontWeight: FontWeight.w600)),
                              if (m.sourceUrl.startsWith('http'))
                                InkWell(
                                  onTap: () => _openSourceUrl(m.sourceUrl),
                                  child: const Text('Xem nguồn',
                                      style: TextStyle(fontSize: 12, color: Color(0xFF005BAA), decoration: TextDecoration.underline, fontWeight: FontWeight.w600)),
                                ),
                            ],
                          ),
                          if (isMobile) ...[const SizedBox(height: 10), SizedBox(width: double.infinity, child: compareBtn)],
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

  Widget _buildSourceCell(MaterialItem item, double width) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${item.sourceName} (${item.verifiedAt})', style: const TextStyle(fontSize: 11.5)),
            if (item.sourceUrl.startsWith('http'))
              InkWell(
                onTap: () => _openSourceUrl(item.sourceUrl),
                child: const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Text('Xem nguồn',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF005BAA), decoration: TextDecoration.underline, fontWeight: FontWeight.w600)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpecBadge(String specUnit) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: const Color(0xFF1B5E20), borderRadius: BorderRadius.circular(6)),
      child: Text('Quy cách: $specUnit', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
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
    _scrollChatToBottom();

    final res = await _service.queryGroundedAI(
      currentUser: _currentUser,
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
          'source_url': res['source_url']?.toString() ?? '',
          'verified_at': res['verified_at'] ?? '',
        });
        _aiLoading = false;
      });
      _scrollChatToBottom();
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
              Text('Hỏi Nhanh Trợ Lý', style: TextStyle(fontSize: isMobile ? 15.5 : 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              const Text('Câu trả lời ngắn dựa trên dữ liệu vườn của bạn và kho vật tư có nguồn kiểm chứng.',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ActionChip(
                    label: const Text('Độ ẩm các khu vườn?', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Độ ẩm đất tại các khu vực canh tác hiện tại là bao nhiêu?'),
                  ),
                  ActionChip(
                    label: const Text('Giá SUMO CANXI-BO?', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Giá và quy cách phân bón NPK Đầu Trâu 20-20-15?'),
                  ),
                  ActionChip(
                    label: const Text('Lưu ý dùng thuốc BVTV?', style: TextStyle(fontSize: 12)),
                    onPressed: () => _sendAIQuestion('Pha bao nhiêu ml thuốc BVTV cho 1 sào ruộng?'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  controller: _aiScrollCtrl,
                  itemCount: _aiMessages.length,
                  itemBuilder: (_, i) {
                    final msg = _aiMessages[i];
                    final isUser = msg['sender'] == 'user';
                    final isRefused = msg['refused'] == true;
                    final sourceUrl = msg['source_url']?.toString() ?? '';
                    return Align(
                      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 5),
                        padding: EdgeInsets.all(isMobile ? 10 : 12),
                        constraints: BoxConstraints(maxWidth: isMobile ? screenWidth * 0.85 : 640),
                        decoration: BoxDecoration(
                          color: isUser ? kForestGreen : (isRefused ? const Color(0xFFFFF3E0) : Colors.white),
                          borderRadius: BorderRadius.circular(12),
                          border: isUser ? null : Border.all(color: isRefused ? kAmberAlert : Colors.grey[300]!),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!isUser)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text('Tổng hợp từ dữ liệu vườn & tài liệu nguồn',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: isRefused ? kAmberAlert : kForestGreen)),
                              ),
                            Text((msg['answer'] ?? '').toString(),
                                style: TextStyle(color: isUser ? Colors.white : Colors.black87, fontSize: 13.5)),
                            if (!isUser && (msg['source_name']?.toString().isNotEmpty ?? false)) ...[
                              const Divider(height: 14),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text('Nguồn: ${msg['source_name']} (${msg['verified_at']})',
                                      style: const TextStyle(fontSize: 11.5, color: Colors.black54, fontWeight: FontWeight.w600)),
                                  if (sourceUrl.startsWith('http'))
                                    InkWell(
                                      onTap: () => _openSourceUrl(sourceUrl),
                                      child: const Text('Xem nguồn',
                                          style: TextStyle(fontSize: 11.5, color: Color(0xFF005BAA), decoration: TextDecoration.underline, fontWeight: FontWeight.w600)),
                                    ),
                                ],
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
                        hintText: isMobile ? 'Hỏi về độ ẩm, vật tư...' : 'Hỏi độ ẩm đất từng khu vườn hoặc giá phân bón...',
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
                        style: ElevatedButton.styleFrom(padding: EdgeInsets.zero, backgroundColor: kForestGreen, foregroundColor: Colors.white),
                        onPressed: () => _sendAIQuestion(_aiInputCtrl.text),
                        child: const Icon(Icons.send, size: 20),
                      ),
                    )
                  else
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: kForestGreen, foregroundColor: Colors.white),
                      icon: const Icon(Icons.send),
                      label: const Text('Hỏi'),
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

  Future<void> _startRealVnpayCheckout(String planCode) async {
    if (_checkoutLoading) return;
    setState(() => _checkoutLoading = true);
    final res = await _service.createVnpayPayment(planCode);
    if (!mounted) return;
    setState(() => _checkoutLoading = false);

    if (res.paymentUrl == null || res.paymentUrl!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.error ?? 'Không mở được cổng thanh toán VNPAY.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    // Chuyển hướng thẳng sang cổng thanh toán VNPAY thật (đã ký HMAC-SHA512 ở backend)
    html.window.location.href = res.paymentUrl!;
  }

  Widget _buildTransactionTile(SubscriptionTx tx) {
    final Color txColor = tx.status == 'PAID'
        ? kForestGreen
        : ((tx.status == 'CANCELLED' || tx.status == 'FAILED') ? Colors.red : kAmberAlert);
    return Card(
      child: ListTile(
        leading: Icon(Icons.receipt_long, color: txColor),
        title: Text('${tx.planName} – ${_currencyFmt.format(tx.amountVnd)}đ',
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        subtitle: Text(
          'Mã đơn: ${tx.vnpTxnRef} • ${DateFormat('dd/MM/yyyy HH:mm').format(tx.createdAt)} • ${tx.settledLabel}',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: txColor, borderRadius: BorderRadius.circular(10)),
          child: Text(tx.statusLabel,
              style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.bold)),
        ),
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
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Gói Sử Dụng Nông Trợ AI',
                      style: TextStyle(fontSize: isMobile ? 15.5 : 17, fontWeight: FontWeight.bold)),
                  TextButton.icon(
                    icon: const Icon(Icons.refresh, size: 17),
                    label: const Text('Cập nhật trạng thái'),
                    onPressed: _refreshAccountAndPayments,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Gói hiện tại: ${_currentUser.planDisplayName} • Hạn dùng đến: ${DateFormat('dd/MM/yyyy').format(_currentUser.trialEndAt)}',
                style: const TextStyle(fontSize: 12.5, color: kForestGreen, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              const Text(
                'Lưu ý: Mức giá gói áp dụng cho phần mềm; bộ cảm biến đo vườn mua rời nếu cần lắp đặt mới.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              if (_checkoutLoading) ...[
                const SizedBox(height: 10),
                const LinearProgressIndicator(color: kForestGreen),
                const SizedBox(height: 4),
                const Text('Đang chuyển sang cổng thanh toán VNPAY...', style: TextStyle(fontSize: 12, color: kForestGreen)),
              ],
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
                      'Cảnh báo độ ẩm & trạng thái thiết bị đo',
                      'Ghi nhật ký đa ảnh & tra cứu vật tư xác minh',
                    ],
                    isCurrent: _currentUser.planType == 'TRIAL_14D',
                    onSelect: null,
                  ),
                  _buildPlanCard(
                    isMobile: isMobile,
                    title: 'Gói Nông hộ',
                    priceText: '99.000đ / tháng',
                    features: const [
                      'Quản lý 1–2 khu vực canh tác',
                      'Lưu trữ lịch sử độ ẩm & nhật ký vườn',
                      'Giao việc cho nhân công chăm sóc vườn',
                      'Thanh toán trực tuyến qua cổng VNPAY',
                    ],
                    isCurrent: _currentUser.planType == 'FARMER_99K',
                    onSelect: _checkoutLoading ? null : () => _startRealVnpayCheckout('FARMER_99K'),
                  ),
                  _buildPlanCard(
                    isMobile: isMobile,
                    title: 'Gói Hợp tác xã',
                    priceText: '499.000đ / tháng',
                    features: const [
                      'Quản lý đồng thời tối đa 6 khu vực canh tác',
                      'Giao việc cho nhiều nhân công chăm sóc',
                      'Theo dõi lịch sử cảnh báo toàn trang trại',
                      'Xuất báo cáo đối chiếu vật tư định kỳ',
                    ],
                    isCurrent: _currentUser.planType == 'COOP_499K',
                    onSelect: _checkoutLoading ? null : () => _startRealVnpayCheckout('COOP_499K'),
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
                            child: Text('Ưu đãi Nông hộ đăng ký sớm & Thiết bị cảm biến',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: kForestGreen)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text('• Gói ưu đãi tháng đầu: 79.000đ / tháng dành cho nông hộ chuyển đổi từ giai đoạn dùng thử.',
                          style: TextStyle(fontSize: 12.5)),
                      const SizedBox(height: 4),
                      const Text('• Bộ cảm biến độ ẩm đất & nhiệt độ không khí: 1.500.000đ / bộ (mua rời một lần, kỹ thuật viên hỗ trợ lắp đặt tận vườn).',
                          style: TextStyle(fontSize: 12.5)),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: isMobile ? double.infinity : null,
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.payment, size: 17),
                          label: const Text('Đăng ký gói Ưu đãi 79.000đ/tháng'),
                          onPressed: _checkoutLoading ? null : () => _startRealVnpayCheckout('PROMO_79K'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              const Text('Lịch sử giao dịch & hóa đơn', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 8),
              if (_transactions.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Text('Chưa có giao dịch thanh toán nào.', style: TextStyle(fontSize: 13, color: Colors.black54)),
                  ),
                )
              else
                ..._transactions.map(_buildTransactionTile),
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
                  child: Text(isCurrent ? 'Đang sử dụng' : 'Thanh toán qua VNPAY'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
