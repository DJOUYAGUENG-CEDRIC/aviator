import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'account_device.dart';
import 'admin_panel.dart';

const Color _page = Color(0xFF08090A);
const Color _panel = Color(0xFF17181B);
const Color _red = Color(0xFFFF1749);
const Color _green = Color(0xFF24B514);
const double _planeSourceWidth = 350;
const double _planeSourceHeight = 200;
// The flight uses the supplied logo, with its propeller blades cropped from
// that same image so their silhouette stays unchanged while they rotate.
const double _planeAssetWidthFraction = .89;
const double _planeAssetPixelWidth = 1930;
const double _planeAssetPixelHeight = 815;
const double _planePropellerCenterX = 366;
const double _planePropellerCenterY = 73.5;
const double _planePropellerSize = 178;
const double _planeRightEdge = 460;
const double _propellerTiltRadians = -10 * math.pi / 180;
const double _rayDriftRadiansPerSecond = math.pi / 15;
const double _layoutDesignWidth = 360;

const List<String> _blackPortraitPhotoIds = [
  'photo-1605980776566-0486c3ac7617',
  'photo-1606939725633-847d73166f9d',
  'photo-1587064712555-6e206484699b',
  'photo-1596766861381-6863da285770',
  'photo-1658497732495-195e173b6d43',
  'photo-1561406636-b80293969660',
  'photo-1602580404246-225af00637ac',
  'photo-1531123897727-8f129e1688ce',
];

const List<String> _animalPhotoIds = [
  'photo-1583795128727-6ec3642408f8',
  'photo-1683744629048-e45d4412456c',
  'photo-1536589961747-e239b2abbec2',
  'photo-1681237597031-c293cc488639',
  'photo-1559076717-8ff5a451e9de',
  'photo-1739391262319-f3659f52bdfa',
  'photo-1740158908172-d1fd95302fad',
];

const List<String> _carPhotoIds = [
  'photo-1654442597358-eaa892e9190e',
  'photo-1638858656199-a40a242c5675',
  'photo-1589750602846-60028879da9b',
  'photo-1626966493804-0dec198cf7fe',
  'photo-1558600999-2fb48b5c1de6',
];

String _profilePhotoUrl(String photoId) =>
    'https://images.unsplash.com/$photoId?auto=format&fit=crop&w=160&h=160&q=75';

List<List<String>> _makeProfilePhotoGroups() => [
      _blackPortraitPhotoIds.map(_profilePhotoUrl).toList(),
      _animalPhotoIds.map(_profilePhotoUrl).toList(),
      _carPhotoIds.map(_profilePhotoUrl).toList(),
      [
        for (final seed in [
          'Aviator-Blue',
          'Aviator-Gold',
          'Aviator-Red',
          'Aviator-Green',
          'Aviator-Purple',
          'Aviator-Sky',
          'Aviator-Sun',
          'Aviator-Night',
        ])
          'https://api.dicebear.com/9.x/avataaars/png?seed=$seed&size=160',
      ],
      [
        for (final gender in ['men', 'women'])
          for (var id = 1; id <= 99; id++)
            'https://randomuser.me/api/portraits/thumb/$gender/$id.jpg',
      ],
    ];

double _layoutScale(BuildContext context) =>
    (MediaQuery.sizeOf(context).width / _layoutDesignWidth)
        .clamp(.72, 1.25)
        .toDouble();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await dotenv.load(fileName: '.env');
    final url = dotenv.env['SUPABASE_URL']?.trim() ?? '';
    final anonKey = dotenv.env['SUPABASE_ANON_KEY']?.trim() ?? '';
    if (url.isEmpty || anonKey.isEmpty) {
      throw const FormatException('Missing Supabase configuration');
    }
    await Supabase.initialize(url: url, publishableKey: anonKey);
    runApp(const AviatorApp());
  } catch (_) {
    runApp(const AviatorApp(configurationError: true));
  }
}

class AviatorApp extends StatelessWidget {
  const AviatorApp({super.key, this.configurationError = false});

  final bool configurationError;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Aviator',
        theme: ThemeData.dark(useMaterial3: true).copyWith(
          scaffoldBackgroundColor: _page,
          colorScheme: const ColorScheme.dark(primary: _red, surface: _panel),
        ),
        home: configurationError
            ? const _ConfigurationErrorScreen()
            : const _AuthGate(),
      );
}

class _ConfigurationErrorScreen extends StatelessWidget {
  const _ConfigurationErrorScreen();

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'La configuration Supabase est manquante ou invalide. '
                'Vérifie SUPABASE_URL et SUPABASE_ANON_KEY dans le fichier .env.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 16),
              ),
            ),
          ),
        ),
      );
}

class _AuthGate extends StatefulWidget {
  const _AuthGate();

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  final SupabaseClient _client = Supabase.instance.client;
  final ValueNotifier<double> _demoBalance = ValueNotifier<double>(10000);
  bool _checkingSession = true;
  bool _showGame = false;
  bool _showAdmin = false;
  bool _gameStarted = false;
  String? _role;
  String? _loginMessage;
  Timer? _accountGuardTimer;

  @override
  void initState() {
    super.initState();
    final user = _client.auth.currentUser;
    if (user == null) {
      _checkingSession = false;
    } else {
      _restoreSession(user.id);
    }
  }

  Future<String> _activeRoleFor(String userId) async {
    final active = await _client.rpc('is_active_account');
    if (active != true) {
      throw const _AccountAccessException(
        'Ce compte est suspendu ou son accès a expiré. Contacte l’administrateur.',
      );
    }

    final profile = await _client
        .from('profiles')
        .select('role')
        .eq('id', userId)
        .maybeSingle();
    final role = profile?['role'] as String?;
    if (role != 'player' && role != 'admin') {
      throw const _AccountAccessException(
        'Aucun profil joueur ou administrateur actif n’est associé à ce compte.',
      );
    }
    if (role == 'player') {
      try {
        await registerAccountDevice(_client);
      } on PostgrestException catch (error) {
        if (error.message.contains('DEVICE_LIMIT_REACHED')) {
          throw const _AccountAccessException(
            'La limite d’appareils de ce compte est atteinte. Contacte l’administrateur pour la modifier.',
          );
        }
        rethrow;
      }
    }
    return role!;
  }

  Future<void> _restoreSession(String userId) async {
    try {
      final role = await _activeRoleFor(userId);
      if (!mounted) return;
      setState(() {
        _role = role;
        _showGame = false;
        _showAdmin = false;
        _gameStarted = false;
        _checkingSession = false;
      });
      _startAccountGuard();
    } on _AccountAccessException catch (error) {
      await _client.auth.signOut();
      if (!mounted) return;
      setState(() {
        _loginMessage = error.message;
        _checkingSession = false;
      });
    } catch (_) {
      await _client.auth.signOut();
      if (!mounted) return;
      setState(() {
        _loginMessage =
            'Vérification du compte impossible. Vérifie la connexion et les migrations Supabase.';
        _checkingSession = false;
      });
    }
  }

  Future<void> _acceptLogin(String userId) async {
    _loginMessage = null;
    try {
      final role = await _activeRoleFor(userId);
      if (!mounted) return;
      setState(() {
        _role = role;
        _demoBalance.value = 10000;
        _showGame = false;
        _showAdmin = false;
        _gameStarted = false;
      });
      _startAccountGuard();
    } on _AccountAccessException catch (error) {
      await _client.auth.signOut();
      if (mounted) setState(() => _loginMessage = error.message);
      rethrow;
    } catch (_) {
      await _client.auth.signOut();
      if (mounted) {
        setState(() => _loginMessage =
            'Vérification du compte impossible. Vérifie la connexion et les migrations Supabase.');
      }
      rethrow;
    }
  }

  Future<void> _signOut() async {
    _accountGuardTimer?.cancel();
    if (_role == 'player') {
      try {
        await unregisterAccountDevice(_client);
      } catch (_) {
        // Sign out still needs to complete if the device registry is offline.
      }
    }
    await _client.auth.signOut();
    if (!mounted) return;
    setState(() {
      _role = null;
      _showGame = false;
      _showAdmin = false;
      _gameStarted = false;
      _demoBalance.value = 10000;
      _loginMessage = null;
      _checkingSession = false;
    });
  }

  void _startAccountGuard() {
    _accountGuardTimer?.cancel();
    _accountGuardTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _recheckActiveAccount(),
    );
  }

  Future<void> _recheckActiveAccount() async {
    if (_role == null || _client.auth.currentUser == null) return;
    try {
      final active = await _client.rpc('is_active_account');
      if (active != true && mounted) {
        _accountGuardTimer?.cancel();
        await _client.auth.signOut();
        if (!mounted) return;
        setState(() {
          _role = null;
          _showGame = false;
          _showAdmin = false;
          _gameStarted = false;
          _demoBalance.value = 10000;
          _loginMessage =
              'Ce compte est suspendu ou son accès a expiré. Contacte l’administrateur.';
        });
        return;
      }
      if (!mounted) return;
      if (_role == 'player') await registerAccountDevice(_client);
    } on PostgrestException catch (error) {
      if (!error.message.contains('DEVICE_LIMIT_REACHED')) return;
      _accountGuardTimer?.cancel();
      await _client.auth.signOut();
      if (!mounted) return;
      setState(() {
        _role = null;
        _showGame = false;
        _showAdmin = false;
        _gameStarted = false;
        _demoBalance.value = 10000;
        _loginMessage = 'La limite d’appareils de ce compte est atteinte. Contacte l’administrateur.';
      });
    } catch (_) {
      // A transient network failure must not be treated as an account ban.
    }
  }

  @override
  void dispose() {
    _accountGuardTimer?.cancel();
    _demoBalance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingSession) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: _red)),
      );
    }
    if (_role != null) {
      final isAdmin = _role == 'admin';
      return Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: _showGame || _showAdmin,
            child: _HomeScreen(
              balance: _demoBalance,
              isAdmin: isAdmin,
              onPlay: () => setState(() {
                _gameStarted = true;
                _showGame = true;
              }),
              onOpenAdmin: () => setState(() => _showAdmin = true),
              onSignOut: _signOut,
            ),
          ),
          if (isAdmin && _showAdmin)
            AdminPanel(
              onOpenGame: () => setState(() {
                _gameStarted = true;
                _showAdmin = false;
                _showGame = true;
              }),
              onBackHome: () => setState(() => _showAdmin = false),
              onSignOut: _signOut,
            ),
          if (_gameStarted)
            Offstage(
              offstage: !_showGame,
              child: TickerMode(
                enabled: _showGame,
                child: AviatorScreen(
                  balance: _demoBalance,
                  isAdmin: isAdmin,
                  onSignOut: _signOut,
                  onHome: () => setState(() {
                    _showGame = false;
                    _showAdmin = false;
                  }),
                  onAdminHome: isAdmin
                      ? () => setState(() {
                            _showGame = false;
                            _showAdmin = true;
                          })
                      : null,
                ),
              ),
            ),
        ],
      );
    }
    return _LoginScreen(
      onAuthenticated: _acceptLogin,
      initialMessage: _loginMessage,
    );
  }
}

class _AccountAccessException implements Exception {
  const _AccountAccessException(this.message);
  final String message;
}

class _LoginScreen extends StatefulWidget {
  const _LoginScreen({required this.onAuthenticated, this.initialMessage});

  final Future<void> Function(String userId) onAuthenticated;
  final String? initialMessage;

  @override
  State<_LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<_LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _hidePassword = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _error = widget.initialMessage;
  }

  @override
  void didUpdateWidget(covariant _LoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialMessage != oldWidget.initialMessage) {
      _error = widget.initialMessage;
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await Supabase.instance.client.auth.signInWithPassword(
        email: _email.text.trim(),
        password: _password.text,
      );
      final user = response.user;
      if (user == null) {
        throw const AuthException('Authentication returned no user');
      }
      await widget.onAuthenticated(user.id);
    } on _AccountAccessException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on AuthException {
      if (mounted) {
        setState(() => _error =
            'Identifiants incorrects. Vérifie ton adresse e-mail et ton mot de passe.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Connexion impossible. Vérifie Internet et la configuration Supabase.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: _panel,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: const Color(0xFF2D2E32)),
                  ),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          height: 82,
                          child: Image.asset(
                            'assets/avion.png',
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.high,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Connexion',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Connecte-toi avec les identifiants fournis par l’administrateur.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Color(0xFFAAAAAF),
                            fontSize: 13,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 22),
                        TextFormField(
                          controller: _email,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.email],
                          enabled: !_busy,
                          decoration: _loginInputDecoration(
                            label: 'Adresse e-mail',
                            icon: Icons.alternate_email,
                          ),
                          validator: (value) =>
                              value == null || !value.trim().contains('@')
                                  ? 'Saisis une adresse e-mail valide.'
                                  : null,
                        ),
                        const SizedBox(height: 13),
                        TextFormField(
                          controller: _password,
                          obscureText: _hidePassword,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.password],
                          enabled: !_busy,
                          onFieldSubmitted: (_) => _submit(),
                          decoration: _loginInputDecoration(
                            label: 'Mot de passe',
                            icon: Icons.lock_outline,
                          ).copyWith(
                            suffixIcon: IconButton(
                              tooltip: _hidePassword
                                  ? 'Afficher le mot de passe'
                                  : 'Masquer le mot de passe',
                              onPressed: () => setState(
                                  () => _hidePassword = !_hidePassword),
                              icon: Icon(
                                _hidePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                color: const Color(0xFFAAAAAF),
                              ),
                            ),
                          ),
                          validator: (value) => value == null || value.isEmpty
                              ? 'Saisis ton mot de passe.'
                              : null,
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 14),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xFFFF7187),
                              fontSize: 13,
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        SizedBox(
                          height: 50,
                          child: ElevatedButton(
                            onPressed: _busy ? null : _submit,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _green,
                              disabledBackgroundColor:
                                  _green.withValues(alpha: .55),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(13),
                              ),
                            ),
                            child: _busy
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text(
                                    'Se connecter',
                                    style: TextStyle(fontSize: 17),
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
        ),
      );

  InputDecoration _loginInputDecoration({
    required String label,
    required IconData icon,
  }) =>
      InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, color: const Color(0xFF92929A)),
        filled: true,
        fillColor: const Color(0xFF101114),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: Color(0xFF2A2B30)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: _red, width: 1.5),
        ),
      );
}

class _HomeScreen extends StatefulWidget {
  const _HomeScreen({
    required this.balance,
    required this.isAdmin,
    required this.onPlay,
    required this.onOpenAdmin,
    required this.onSignOut,
  });

  final ValueNotifier<double> balance;
  final bool isAdmin;
  final VoidCallback onPlay;
  final VoidCallback onOpenAdmin;
  final VoidCallback onSignOut;

  @override
  State<_HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<_HomeScreen> {
  final _newBalance = TextEditingController();
  final _balanceFocus = FocusNode();
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _syncBalanceField();
    widget.balance.addListener(_syncBalanceField);
  }

  void _syncBalanceField() {
    if (_balanceFocus.hasFocus) return;
    _newBalance.text = widget.balance.value.toStringAsFixed(2);
  }

  @override
  void dispose() {
    widget.balance.removeListener(_syncBalanceField);
    _newBalance.dispose();
    _balanceFocus.dispose();
    super.dispose();
  }

  void _saveBalance() {
    final value = double.tryParse(_newBalance.text.trim().replaceAll(',', '.'));
    if (value == null || !value.isFinite || value < 0) {
      _showMessage('Saisis un solde valide, égal ou supérieur à 0.');
      return;
    }
    widget.balance.value = value;
    _balanceFocus.unfocus();
    _showMessage('Solde de démonstration mis à jour.');
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _page,
        titleSpacing: 12 * scale,
        title: Row(
          children: [
            SizedBox(
              width: 42 * scale,
              height: 34 * scale,
              child: Image.asset(
                'assets/avion.png',
                fit: BoxFit.contain,
                filterQuality: FilterQuality.high,
              ),
            ),
            SizedBox(width: 8 * scale),
            Text(
              'Aviator',
              style: TextStyle(
                fontFamily: 'serif',
                fontStyle: FontStyle.italic,
                fontWeight: FontWeight.w900,
                color: _red,
                fontSize: 22 * scale,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Se déconnecter',
            onPressed: widget.onSignOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: IndexedStack(
        index: _selectedIndex,
        children: [_buildHome(scale), _buildWallet(scale)],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        backgroundColor: _panel,
        indicatorColor: _green.withValues(alpha: .22),
        onDestinationSelected: (index) {
          if (widget.isAdmin && index == 2) {
            widget.onOpenAdmin();
            return;
          }
          setState(() => _selectedIndex = index);
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Accueil',
          ),
          const NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet),
            label: 'Solde',
          ),
          if (widget.isAdmin)
            const NavigationDestination(
              icon: Icon(Icons.admin_panel_settings_outlined),
              selectedIcon: Icon(Icons.admin_panel_settings),
              label: 'Admin',
            ),
        ],
      ),
    );
  }

  Widget _buildHome(double scale) => ListView(
        padding:
            EdgeInsets.fromLTRB(16 * scale, 12 * scale, 16 * scale, 24 * scale),
        children: [
          Container(
            padding: EdgeInsets.all(18 * scale),
            decoration: BoxDecoration(
              color: _panel,
              borderRadius: BorderRadius.circular(20 * scale),
              border: Border.all(color: const Color(0xFF2A2B30)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.isAdmin ? 'Espace administrateur' : 'Bienvenue',
                  style: TextStyle(
                    color: const Color(0xFFAAAAAF),
                    fontSize: 13 * scale,
                  ),
                ),
                SizedBox(height: 5 * scale),
                Text(
                  'Prêt pour une nouvelle manche ?',
                  style: TextStyle(
                    fontSize: 20 * scale,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 17 * scale),
                _balanceCard(scale),
                SizedBox(height: 15 * scale),
                SizedBox(
                  width: double.infinity,
                  height: 54 * scale,
                  child: FilledButton.icon(
                    onPressed: widget.onPlay,
                    style: FilledButton.styleFrom(
                      backgroundColor: _green,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13 * scale),
                      ),
                    ),
                    icon: const Icon(Icons.flight_takeoff),
                    label: Text(
                      'Jouer',
                      style: TextStyle(
                        fontSize: 18 * scale,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (widget.isAdmin) ...[
            SizedBox(height: 14 * scale),
            _homeActionCard(
              scale: scale,
              icon: Icons.admin_panel_settings_outlined,
              title: 'Administration',
              subtitle: 'Comptes, blocage et durée d’accès',
              onTap: widget.onOpenAdmin,
            ),
          ],
        ],
      );

  Widget _buildWallet(double scale) => ListView(
        padding:
            EdgeInsets.fromLTRB(16 * scale, 14 * scale, 16 * scale, 24 * scale),
        children: [
          Text(
            'Mon solde',
            style: TextStyle(
              fontSize: 22 * scale,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: 5 * scale),
          Text(
            'Solde local de démonstration en XAF.',
            style: TextStyle(
              color: const Color(0xFFAAAAAF),
              fontSize: 13 * scale,
            ),
          ),
          SizedBox(height: 16 * scale),
          _balanceCard(scale),
          SizedBox(height: 14 * scale),
          Container(
            padding: EdgeInsets.all(16 * scale),
            decoration: BoxDecoration(
              color: _panel,
              borderRadius: BorderRadius.circular(18 * scale),
              border: Border.all(color: const Color(0xFF2A2B30)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _newBalance,
                  focusNode: _balanceFocus,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Nouveau solde XAF',
                    filled: true,
                    fillColor: const Color(0xFF101114),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12 * scale),
                    ),
                  ),
                ),
                SizedBox(height: 12 * scale),
                SizedBox(
                  height: 48 * scale,
                  child: FilledButton.icon(
                    onPressed: _saveBalance,
                    style: FilledButton.styleFrom(
                      backgroundColor: _green,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Enregistrer le solde'),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: 14 * scale),
          SizedBox(
            height: 48 * scale,
            child: OutlinedButton.icon(
              onPressed: widget.onPlay,
              icon: const Icon(Icons.flight_takeoff),
              label: const Text('Jouer'),
            ),
          ),
        ],
      );

  Widget _balanceCard(double scale) => ValueListenableBuilder<double>(
        valueListenable: widget.balance,
        builder: (context, balance, _) => Container(
          padding: EdgeInsets.all(15 * scale),
          decoration: BoxDecoration(
            color: const Color(0xFF101114),
            borderRadius: BorderRadius.circular(15 * scale),
          ),
          child: Row(
            children: [
              Container(
                width: 42 * scale,
                height: 42 * scale,
                decoration: BoxDecoration(
                  color: _green.withValues(alpha: .15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.account_balance_wallet_outlined,
                  color: const Color(0xFF8BE777),
                  size: 22 * scale,
                ),
              ),
              SizedBox(width: 11 * scale),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Solde disponible',
                      style: TextStyle(
                        color: const Color(0xFFAAAAAF),
                        fontSize: 12 * scale,
                      ),
                    ),
                    SizedBox(height: 3 * scale),
                    Text(
                      '${_formatMoney(balance)} XAF',
                      style: TextStyle(
                        fontSize: 20 * scale,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (_selectedIndex == 0)
                IconButton(
                  tooltip: 'Modifier le solde',
                  onPressed: () => setState(() => _selectedIndex = 1),
                  icon: const Icon(Icons.edit_outlined),
                ),
            ],
          ),
        ),
      );

  Widget _homeActionCard({
    required double scale,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) =>
      Material(
        color: _panel,
        borderRadius: BorderRadius.circular(16 * scale),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16 * scale),
          child: Padding(
            padding: EdgeInsets.all(15 * scale),
            child: Row(
              children: [
                Icon(icon, color: const Color(0xFFAAAAAF), size: 25 * scale),
                SizedBox(width: 12 * scale),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: TextStyle(
                              fontSize: 15 * scale,
                              fontWeight: FontWeight.w700)),
                      SizedBox(height: 3 * scale),
                      Text(subtitle,
                          style: TextStyle(
                              fontSize: 12 * scale,
                              color: const Color(0xFFAAAAAF))),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right,
                    color: const Color(0xFF77777E), size: 22 * scale),
              ],
            ),
          ),
        ),
      );
}

class AviatorScreen extends StatefulWidget {
  const AviatorScreen({
    super.key,
    required this.balance,
    required this.onSignOut,
    required this.onHome,
    this.isAdmin = false,
    this.onAdminHome,
  });

  final ValueNotifier<double> balance;
  final VoidCallback onSignOut;
  final VoidCallback onHome;
  final bool isAdmin;
  final VoidCallback? onAdminHome;

  @override
  State<AviatorScreen> createState() => _AviatorScreenState();
}

class _AviatorScreenState extends State<AviatorScreen>
    with TickerProviderStateMixin {
  late final AnimationController _flight;
  late final AnimationController _countdown;
  late final AnimationController _propeller;
  late final Animation<double> _propellerScaleY;
  late final AnimationController _crashExit;
  bool _flying = false;
  bool _crashed = false;
  bool _alive = true;
  double _crashAt = 100;
  String _betsTab = 'All Bets';
  final List<double> _history = [];
  final math.Random _random = math.Random();
  final Set<int> _cashoutsInFlight = <int>{};
  final List<_BetPanelModel> _betPanels = [
    _BetPanelModel(),
    _BetPanelModel(),
  ];
  List<_BetInfo> _bets = [];
  List<_BetInfo> _previousBets = [];
  bool _roundResolved = false;
  int _roundInitialPlayerCount = 1;
  _CashoutNotice? _cashoutNotice;
  Timer? _cashoutNoticeTimer;
  Timer? _roundTickTimer;
  RealtimeChannel? _roundChannel;
  int? _sharedRoundId;
  String _sharedStatus = 'connecting';
  DateTime? _scheduledStartAt;
  DateTime? _roundStartedAt;
  DateTime? _roundFinishedAt;
  Duration _serverClockOffset = Duration.zero;
  String? _roundSyncError;
  bool _roundSyncReady = false;
  bool _roundSyncing = false;
  bool _sharedHistoryLoaded = false;

  double get _balance => widget.balance.value;

  @override
  void initState() {
    super.initState();
    _flight = AnimationController(
      vsync: this,
      duration: _flightDuration(100),
    );
    _countdown = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5000),
    );
    _crashExit = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    )..addStatusListener(_onCrashExitStatus);
    _propeller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 530),
    )..repeat();
    _propellerScaleY = TweenSequence<double>([
      TweenSequenceItem<double>(
        tween: ConstantTween<double>(.92),
        weight: 15,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: .92, end: .71)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 10,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: .71, end: .92)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 15,
      ),
      TweenSequenceItem<double>(
        tween: ConstantTween<double>(.92),
        weight: 25,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: .92, end: 1)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 20,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: 1, end: .92)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 15,
      ),
    ]).animate(_propeller);
    _flight.addListener(_applyAutomaticCashouts);
    _connectSharedRounds();
  }

  Future<void> _connectSharedRounds() async {
    try {
      final client = Supabase.instance.client;
      _roundChannel = client
          .channel('aviator-shared-round-states')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'game_round_states',
            callback: (_) => unawaited(_refreshSharedRound()),
          )
          .subscribe();

      await _refreshSharedRound();
      if (!_alive) return;
      _roundTickTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_refreshSharedRound()),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _roundSyncError = _sharedRoundErrorText(error);
        _roundSyncReady = false;
      });
    }
  }

  String _sharedRoundErrorText(Object error) {
    final text = error.toString();
    if (text.contains('advance_shared_game_round') ||
        text.contains('game_round_states')) {
      return 'Manches partagées indisponibles. Exécute la migration Supabase 20261208000100_shared_round_engine.sql.';
    }
    return 'Connexion aux manches du serveur impossible. Vérifie Internet et ta connexion.';
  }

  Future<void> _refreshSharedRound() async {
    if (!_alive || _roundSyncing) return;
    _roundSyncing = true;
    try {
      final result =
          await Supabase.instance.client.rpc('advance_shared_game_round');
      if (!_alive || !mounted) return;
      if (result is! Map) {
        throw const FormatException('Réponse de manche serveur invalide.');
      }
      final round = Map<String, dynamic>.from(result);
      final serverNow = DateTime.tryParse('${round['server_now'] ?? ''}');
      if (serverNow != null) {
        _serverClockOffset =
            serverNow.toUtc().difference(DateTime.now().toUtc());
      }
      setState(() {
        _roundSyncError = null;
        _roundSyncReady = true;
        _applySharedRound(round);
      });
      if (!_sharedHistoryLoaded) await _loadSharedHistory();
    } catch (error) {
      if (!_alive || !mounted) return;
      setState(() {
        _roundSyncError = _sharedRoundErrorText(error);
        _roundSyncReady = false;
      });
    } finally {
      _roundSyncing = false;
    }
  }

  Future<void> _loadSharedHistory() async {
    _sharedHistoryLoaded = true;
    try {
      final response = await Supabase.instance.client
          .from('game_round_states')
          .select('crash_multiplier')
          .eq('status', 'crashed')
          .order('round_number', ascending: false)
          .limit(10);
      if (!_alive || !mounted) return;
      final values = (response as List)
          .map((row) => row['crash_multiplier'])
          .map((value) =>
              value is num ? value.toDouble() : double.tryParse('$value'))
          .whereType<double>()
          .toList();
      setState(() {
        _history
          ..clear()
          ..addAll(values);
      });
    } catch (_) {
      _sharedHistoryLoaded = false;
    }
  }

  void _applySharedRound(Map<String, dynamic> round) {
    final roundIdValue = round['round_id'];
    final roundId = roundIdValue is num
        ? roundIdValue.toInt()
        : int.tryParse('$roundIdValue');
    if (roundId == null) return;
    final status = '${round['status'] ?? 'waiting'}';
    final crashValue = round['crash_multiplier'];
    final crashAt = crashValue == null
        ? null
        : crashValue is num
            ? crashValue.toDouble()
            : double.tryParse('$crashValue');
    _scheduledStartAt =
        DateTime.tryParse('${round['scheduled_start_at'] ?? ''}')?.toUtc();
    _roundStartedAt =
        DateTime.tryParse('${round['started_at'] ?? ''}')?.toUtc();
    _roundFinishedAt =
        DateTime.tryParse('${round['finished_at'] ?? ''}')?.toUtc();

    final isNewRound = roundId != _sharedRoundId;
    if (isNewRound) {
      // A player can place a bet during the inter-round pause before the
      // server publishes the next round id. Keep those pending tickets and
      // attach them to the new round instead of silently discarding them.
      final pendingTickets = _betPanels
          .where((panel) =>
              panel.status == _PlayerBetStatus.pending &&
              panel.ticket != null)
          .map((panel) => panel.ticket!)
          .toList();
      _flight.stop(canceled: false);
      _crashExit.reset();
      _sharedRoundId = roundId;
      _crashAt = 100;
      _flying = false;
      _crashed = false;
      _roundResolved = false;
      for (final panel in _betPanels) {
        if (panel.status != _PlayerBetStatus.pending) {
          panel.ticket = null;
          panel.status = _PlayerBetStatus.none;
        }
        panel.queuedForNextRound = false;
      }
      _bets = [..._makeFakeBets(), ...pendingTickets];
      _roundInitialPlayerCount = _bets.length;
      _sharedStatus = 'waiting';
    } else {}

    if (status == 'waiting') {
      if (isNewRound || _sharedStatus != 'waiting') {
        _sharedStatus = 'waiting';
        _crashAt = 100;
        _flying = false;
        _crashed = false;
        _roundResolved = false;
        final scheduled = _scheduledStartAt;
        final remaining = scheduled == null
            ? const Duration(seconds: 5)
            : scheduled.difference(_serverNow).isNegative
                ? Duration.zero
                : scheduled.difference(_serverNow);
        _countdown.duration = const Duration(seconds: 5);
        final progress =
            (1 - remaining.inMilliseconds / 5000).clamp(0.0, 1.0).toDouble();
        _countdown.forward(from: progress);
      }
      return;
    }

    if (status == 'flying') {
      if (isNewRound || _sharedStatus != 'flying') {
        _sharedStatus = 'flying';
        _countdown.stop(canceled: false);
        for (var i = 0; i < _betPanels.length; i++) {
          final panel = _betPanels[i];
          if (panel.status == _PlayerBetStatus.pending) {
            panel.status = _PlayerBetStatus.active;
          } else if (panel.status == _PlayerBetStatus.none && panel.autoBet) {
            _addPanelBet(i, activeImmediately: true);
          }
        }
        _roundInitialPlayerCount = _bets.length;
        _crashed = false;
        _flying = true;
        _crashAt = 100;
        _roundResolved = false;
        final elapsed = _elapsedRoundSeconds;
        final durationSeconds = _flightDuration(100).inMicroseconds /
            Duration.microsecondsPerSecond;
        final progress = (elapsed / durationSeconds).clamp(0.0, 1.0).toDouble();
        _flight.forward(from: progress);
      }
      return;
    }

    if (status == 'crashed') {
      _crashAt = crashAt ?? _crashAt;
      if (!_roundResolved) {
        _sharedStatus = 'crashed';
        _roundResolved = true;
        _flight.stop(canceled: false);
        _flying = false;
        _crashed = true;
        for (final bet in _bets) {
          if (!bet.isPlayer && bet.exitAt != null && bet.exitAt! > _crashAt) {
            bet.exitAt = null;
          }
        }
        _previousBets = List<_BetInfo>.of(_bets);
        for (final panel in _betPanels) {
          if (panel.status == _PlayerBetStatus.active) {
            panel.status = _PlayerBetStatus.none;
            panel.ticket = null;
            panel.queuedForNextRound = false;
          }
        }
        if (_history.isEmpty || _history.first != _crashAt) {
          _history.insert(0, _crashAt);
        }
        if (_history.length > 10) _history.removeLast();
        unawaited(_crashExit.forward(from: 0));
      }
    }
  }

  void _onCrashExitStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed ||
        !_alive ||
        !mounted ||
        !_roundResolved ||
        _sharedStatus != 'crashed') {
      return;
    }

    // The server waits five seconds after the crash before opening the next
    // round. Show the partner screen during that pause instead of leaving the
    // just-crashed plane on screen until the next database row appears.
    final pauseEndsAt =
        (_roundFinishedAt ?? _serverNow).add(const Duration(seconds: 5));
    final remaining = pauseEndsAt.difference(_serverNow);
    final progress = (1 - remaining.inMilliseconds / 5000)
        .clamp(0.0, 1.0)
        .toDouble();
    _countdown.duration = const Duration(seconds: 5);
    setState(() {
      _sharedStatus = 'waiting';
      _crashed = false;
      _flying = false;
    });
    _countdown.forward(from: progress);
  }

  DateTime get _serverNow => DateTime.now().toUtc().add(_serverClockOffset);

  double get _elapsedRoundSeconds {
    final startedAt = _roundStartedAt;
    if (startedAt == null) return 0;
    return math.max(
        0.0,
        _serverNow.difference(startedAt).inMicroseconds /
            Duration.microsecondsPerSecond);
  }

  Duration _flightDuration(double crashAt) {
    const logGrowthPerSecond = .082;
    final milliseconds = (math.log(crashAt) / logGrowthPerSecond * 1000)
        .round()
        .clamp(500, 60000)
        .toInt();
    return Duration(milliseconds: milliseconds);
  }

  List<_BetInfo> _makeFakeBets() {
    const colors = [
      Color(0xFFBCA58A),
      Color(0xFFD9B31D),
      Color(0xFF95B6C4),
      Color(0xFFE0E0D8),
      Color(0xFF31A9B5),
      Color(0xFFF2C834),
      Color(0xFFD74957),
      Color(0xFFF0C21B),
      Color(0xFF7295A5),
      Color(0xFFA5B7BC),
      Color(0xFF8DBF63),
      Color(0xFFBE82A4),
      Color(0xFF69A5D0),
      Color(0xFFD69A63),
    ];
    final previousAvatars =
        _previousBets.take(14).map((bet) => bet.avatarUrl).toSet();
    final avatarGroups = _makeProfilePhotoGroups();
    for (final group in avatarGroups) {
      group.shuffle(_random);
    }
    final avatarPool = <String>[];
    while (avatarPool.length < 32) {
      var addedInPass = false;
      for (final group in avatarGroups) {
        final freshPhoto = group.cast<String?>().firstWhere(
              (url) =>
                  url != null &&
                  !previousAvatars.contains(url) &&
                  !avatarPool.contains(url),
              orElse: () => null,
            );
        if (freshPhoto != null) {
          avatarPool.add(freshPhoto);
          addedInPass = true;
        }
      }
      if (!addedInPass) break;
    }
    if (avatarPool.isEmpty) {
      avatarPool.addAll(avatarGroups.expand((group) => group.take(1)));
    }
    final count = 500 + _random.nextInt(1001);
    final entries = <_BetInfo>[];
    for (var i = 0; i < count; i++) {
      final stake = 6000 + _random.nextDouble() * 40000;
      final first = String.fromCharCode(97 + _random.nextInt(26));
      final suffix = _random.nextInt(100).toString().padLeft(2, '0');
      entries.add(_BetInfo(
        avatarColor: colors[_random.nextInt(colors.length)],
        avatarUrl: avatarPool[i % avatarPool.length],
        name: '$first***$suffix',
        stake: stake,
        exitAt: null,
      ));
    }

    // Keep at least 40% of the round's starting count visible. The first bot
    // cashes out as the flight begins, then cashouts become denser as the
    // multiplier rises so the displayed player count falls progressively faster.
    final minimumRemainingPlayers = (count * 40 / 100).ceil();
    final botWinLimit = math.max(0, count - minimumRemainingPlayers).toInt();
    final winnerCount = botWinLimit;
    if (_crashAt > 1 && winnerCount > 0) {
      final winnerIndexes = List<int>.generate(count, (index) => index)
        ..shuffle(_random);
      entries[winnerIndexes.first].exitAt = 1.0001;
      for (var i = 1; i < winnerCount; i++) {
        final fraction = i / math.max(1, winnerCount - 1);
        final progress = .92 * math.pow(fraction, .68);
        entries[winnerIndexes[i]].exitAt = math.exp(
          math.log(_crashAt) * progress,
        );
      }
    }

    entries.sort((a, b) => b.stake.compareTo(a.stake));
    for (var i = 0; i < math.min(14, entries.length); i++) {
      entries[i].avatarUrl = avatarPool[i];
    }
    return entries;
  }

  String _randomAvatarUrl() {
    final group = _makeProfilePhotoGroups()[_random.nextInt(5)];
    return group[_random.nextInt(group.length)];
  }

  int get _activePlayers {
    final activeCount = _bets
        .where((bet) => bet.exitAt == null || bet.exitAt! > _multiplier)
        .length;
    final minimumCount = (_roundInitialPlayerCount * 40 / 100).ceil();
    return math.max(minimumCount, activeCount).clamp(0, _bets.length).toInt();
  }

  List<_BetInfo> get _topCurrentPlayers {
    final players = <_BetInfo>[
      ..._bets.where((bet) => bet.isPlayer),
      ..._bets.where((bet) => !bet.isPlayer).take(3),
    ];
    return players.take(3).toList();
  }

  bool _addPanelBet(
    int index, {
    bool activeImmediately = false,
    bool forNextRound = false,
  }) {
    final panel = _betPanels[index];
    final stake = panel.stake;
    if (panel.status != _PlayerBetStatus.none ||
        !stake.isFinite ||
        stake <= 0 ||
        stake > _balance) {
      return false;
    }

    final bet = _BetInfo(
      avatarColor: const Color(0xFF7197AE),
      avatarUrl: _randomAvatarUrl(),
      name: index == 0 ? 'y***u' : 'y***2',
      stake: stake,
      exitAt: null,
      isPlayer: true,
    );
    panel.ticket = bet;
    panel.status =
        activeImmediately ? _PlayerBetStatus.active : _PlayerBetStatus.pending;
    panel.queuedForNextRound = forNextRound;
    widget.balance.value -= stake;
    if (!forNextRound) _bets.add(bet);
    return true;
  }

  void _requestPanelBet(int index) {
    final queueForNextRound = _sharedStatus == 'flying' && _flying;
    final canBetForCurrentRound =
        _sharedStatus == 'waiting' && !_flying && !_crashed;
    if (!_roundSyncReady ||
        _crashed ||
        (!canBetForCurrentRound && !queueForNextRound)) {
      _showBetMessage('La manche du serveur n’est pas encore prête.');
      return;
    }
    final panel = _betPanels[index];
    if (panel.stake <= 0) {
      _showBetMessage('Saisis un montant valide.');
      return;
    }
    if (panel.stake > _balance) {
      _showBetMessage('Solde insuffisant.');
      return;
    }
    setState(() => _addPanelBet(index, forNextRound: queueForNextRound));
  }

  void _handlePanelAction(int index) {
    final status = _betPanels[index].status;
    if (status == _PlayerBetStatus.active) {
      unawaited(_cashOutPanel(index));
    } else if (status == _PlayerBetStatus.pending) {
      _cancelPanelBet(index);
    } else if (status == _PlayerBetStatus.none) {
      _requestPanelBet(index);
    }
  }

  void _cancelPanelBet(int index) {
    final panel = _betPanels[index];
    final bet = panel.ticket;
    if (panel.status != _PlayerBetStatus.pending || bet == null) {
      return;
    }
    setState(() {
      _bets.remove(bet);
      widget.balance.value += bet.stake;
      panel.ticket = null;
      panel.status = _PlayerBetStatus.none;
      panel.queuedForNextRound = false;
    });
  }

  Future<void> _cashOutPanel(int index) async {
    await _requestServerCashout(index);
  }

  Future<void> _requestServerCashout(int index, {double? target}) async {
    if (!_roundSyncReady ||
        !_flying ||
        _sharedRoundId == null ||
        _cashoutsInFlight.contains(index) ||
        _betPanels[index].status != _PlayerBetStatus.active) {
      return;
    }
    _cashoutsInFlight.add(index);
    try {
      final result = await Supabase.instance.client.rpc(
        'validate_shared_round_cashout',
        params: {
          'p_round_id': _sharedRoundId,
          'p_target_multiplier': target,
        },
      );
      final cashoutAt =
          result is num ? result.toDouble() : double.tryParse('$result');
      if (cashoutAt == null || !mounted || !_alive) return;
      setState(() => _settlePanelBet(index, cashoutAt));
    } catch (_) {
      if (mounted && _alive) {
        _showBetMessage('Cashout non confirmé par le serveur.');
      }
    } finally {
      _cashoutsInFlight.remove(index);
    }
  }

  bool _settlePanelBet(int index, double cashoutAt) {
    final panel = _betPanels[index];
    final bet = panel.ticket;
    if (panel.status != _PlayerBetStatus.active || bet == null) return false;
    bet.exitAt = cashoutAt;
    panel.status = _PlayerBetStatus.none;
    panel.ticket = null;
    panel.queuedForNextRound = false;
    widget.balance.value += bet.stake * cashoutAt;
    _cashoutNoticeTimer?.cancel();
    _cashoutNotice = _CashoutNotice(
      multiplier: cashoutAt,
      amount: bet.stake * cashoutAt,
    );
    _cashoutNoticeTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      setState(() => _cashoutNotice = null);
    });
    return true;
  }

  void _dismissCashoutNotice() {
    _cashoutNoticeTimer?.cancel();
    setState(() => _cashoutNotice = null);
  }

  void _applyAutomaticCashouts() {
    if (!_alive || !_flying) return;
    for (var i = 0; i < _betPanels.length; i++) {
      final panel = _betPanels[i];
      final target = panel.autoCashoutTarget;
      if (panel.autoCashout &&
          panel.status == _PlayerBetStatus.active &&
          target > 1 &&
          target <= 100 &&
          _multiplier >= target) {
        unawaited(_requestServerCashout(i, target: target));
      }
    }
  }

  void _showBetMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
      ));
  }

  double get _multiplier {
    if (_flying) {
      return math.exp(.082 * _elapsedRoundSeconds).clamp(1.0, 100.0).toDouble();
    }
    return _crashed ? _crashAt : 1.0;
  }

  @override
  void dispose() {
    _alive = false;
    _roundTickTimer?.cancel();
    final channel = _roundChannel;
    if (channel != null) {
      unawaited(Supabase.instance.client.removeChannel(channel));
    }
    _flight.dispose();
    _countdown.dispose();
    _propeller.dispose();
    _crashExit.dispose();
    _cashoutNoticeTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                _TopControls(
                  balance: _balance,
                  onBackHome: widget.onHome,
                  onAddDemoCredits: () {
                    setState(() => widget.balance.value += 10000);
                    _showBetMessage('10 000 XAF de démonstration ajoutés.');
                  },
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(0, 0, 0, 10 * scale),
                    children: [
                      _GameHeader(
                        balance: _balance,
                        onSignOut: widget.onSignOut,
                        isAdmin: widget.isAdmin,
                        onAdminHome: widget.onAdminHome,
                      ),
                      if (_roundSyncError != null)
                        Container(
                          margin: EdgeInsets.fromLTRB(
                              9 * scale, 5 * scale, 9 * scale, 2 * scale),
                          padding: EdgeInsets.symmetric(
                              horizontal: 10 * scale, vertical: 7 * scale),
                          decoration: BoxDecoration(
                            color: const Color(0xFF38131A),
                            borderRadius: BorderRadius.circular(8 * scale),
                          ),
                          child: Text(
                            _roundSyncError!,
                            style: TextStyle(
                              color: const Color(0xFFFFAAB8),
                              fontSize: 11 * scale,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      _HistoryStrip(values: _history),
                      AnimatedBuilder(
                        animation: Listenable.merge(
                          [_flight, _countdown, _propeller, _crashExit],
                        ),
                        builder: (context, _) => _FlightSurface(
                          progress:
                              _flying ? _flight.value : (_crashed ? 1 : 0),
                          flightElapsedSeconds: _flying || _crashed
                              ? _flight.value *
                                  (_flight.duration?.inMicroseconds ?? 0) /
                                  Duration.microsecondsPerSecond
                              : 0.0,
                          exitProgress: _crashed ? _crashExit.value : 0,
                          propellerScaleY: _propellerScaleY.value,
                          countdown: _countdown.value,
                          waiting: !_flying && !_crashed,
                          flying: _flying,
                          crashed: _crashed,
                          multiplier: _multiplier,
                          playerCount: _activePlayers,
                          players: _topCurrentPlayers,
                        ),
                      ),
                      SizedBox(height: 5 * scale),
                      AnimatedBuilder(
                        animation: _flight,
                        builder: (context, _) => _BetPanel(
                          key: const ValueKey('bet-panel-0'),
                          model: _betPanels[0],
                          isFlying: _flying,
                          isCrashed: _crashed,
                          canPlaceBet: _roundSyncReady &&
                              !_crashed &&
                              ((_sharedStatus == 'waiting' && !_flying) ||
                                  (_sharedStatus == 'flying' && _flying)),
                          multiplier: _multiplier,
                          onStakeChanged: (value) =>
                              setState(() => _betPanels[0].stake = value),
                          onAutoBetChanged: (value) =>
                              setState(() => _betPanels[0].autoBet = value),
                          onAutoCashoutChanged: (value) =>
                              setState(() => _betPanels[0].autoCashout = value),
                          onAutoCashoutTargetChanged: (value) => setState(
                              () => _betPanels[0].autoCashoutTarget = value),
                          onPrimaryAction: () => _handlePanelAction(0),
                        ),
                      ),
                      SizedBox(height: 5 * scale),
                      AnimatedBuilder(
                        animation: _flight,
                        builder: (context, _) => _BetPanel(
                          key: const ValueKey('bet-panel-1'),
                          model: _betPanels[1],
                          isFlying: _flying,
                          isCrashed: _crashed,
                          canPlaceBet: _roundSyncReady &&
                              !_crashed &&
                              ((_sharedStatus == 'waiting' && !_flying) ||
                                  (_sharedStatus == 'flying' && _flying)),
                          multiplier: _multiplier,
                          onStakeChanged: (value) =>
                              setState(() => _betPanels[1].stake = value),
                          onAutoBetChanged: (value) =>
                              setState(() => _betPanels[1].autoBet = value),
                          onAutoCashoutChanged: (value) =>
                              setState(() => _betPanels[1].autoCashout = value),
                          onAutoCashoutTargetChanged: (value) => setState(
                              () => _betPanels[1].autoCashoutTarget = value),
                          onPrimaryAction: () => _handlePanelAction(1),
                        ),
                      ),
                      SizedBox(height: 5 * scale),
                      AnimatedBuilder(
                        animation: _flight,
                        builder: (context, _) => _BetsBoard(
                          bets: _bets,
                          previousBets: _previousBets,
                          selected: _betsTab,
                          onSelect: (tab) => setState(() => _betsTab = tab),
                          multiplier: _multiplier,
                          roundResolved: _roundResolved,
                          activePlayers: _activePlayers,
                        ),
                      ),
                      SizedBox(height: 4 * scale),
                      const _FairPlayFooter(),
                    ],
                  ),
                ),
              ],
            ),
            if (_cashoutNotice != null)
              Positioned(
                top: 5 * scale,
                left: 8 * scale,
                right: 8 * scale,
                child: _CashoutNoticeBanner(
                  notice: _cashoutNotice!,
                  onDismiss: _dismissCashoutNotice,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TopControls extends StatelessWidget {
  const _TopControls({
    required this.balance,
    required this.onBackHome,
    required this.onAddDemoCredits,
  });

  final double balance;
  final VoidCallback onBackHome;
  final VoidCallback onAddDemoCredits;

  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    return SizedBox(
      height: 58 * scale,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 17 * scale),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Retour à l’accueil',
              onPressed: onBackHome,
              icon: Icon(Icons.arrow_back, size: 25 * scale),
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: 35 * scale,
                height: 42 * scale,
              ),
            ),
            const Spacer(),
            Container(
              padding: EdgeInsets.fromLTRB(
                  13 * scale, 5 * scale, 5 * scale, 5 * scale),
              decoration: BoxDecoration(
                color: const Color(0xFF2A2B2F),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${_formatMoney(balance)} F',
                    style: TextStyle(
                      fontSize: 14 * scale,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(width: 7 * scale),
                  GestureDetector(
                    onTap: onAddDemoCredits,
                    child: Container(
                      width: 25 * scale,
                      height: 25 * scale,
                      decoration: const BoxDecoration(
                        color: Color(0xFF424DE7),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.add, size: 19 * scale),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: 13 * scale),
            Container(
              width: 30 * scale,
              height: 28 * scale,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(5),
              ),
              child:
                  Icon(Icons.play_arrow, size: 20 * scale, color: Colors.black),
            ),
            SizedBox(width: 12 * scale),
            Icon(Icons.star_border, size: 29 * scale),
            SizedBox(width: 12 * scale),
            Icon(Icons.fullscreen, size: 29 * scale),
          ],
        ),
      ),
    );
  }
}

class _GameHeader extends StatelessWidget {
  const _GameHeader({
    required this.balance,
    required this.onSignOut,
    required this.isAdmin,
    this.onAdminHome,
  });
  final double balance;
  final VoidCallback onSignOut;
  final bool isAdmin;
  final VoidCallback? onAdminHome;
  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    return Container(
      height: 40 * scale,
      color: const Color(0xFF151517),
      child: Row(
        children: [
          SizedBox(
            width: 44 * scale,
            height: 30 * scale,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.asset(
                'assets/avion.png',
                fit: BoxFit.contain,
                filterQuality: FilterQuality.high,
              ),
            ),
          ),
          SizedBox(width: 8 * scale),
          Text(
            'Aviator',
            style: TextStyle(
              fontFamily: 'serif',
              fontStyle: FontStyle.italic,
              fontWeight: FontWeight.w900,
              fontSize: 22 * scale,
              color: _red,
              letterSpacing: -1.5 * scale,
            ),
          ),
          const Spacer(),
          Text(
            '${_formatMoney(balance)} XAF',
            style: TextStyle(
              fontSize: 15 * scale,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(width: 10 * scale),
          PopupMenuButton<String>(
            tooltip: 'Menu du compte',
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: 30 * scale,
              height: 30 * scale,
            ),
            onSelected: (value) {
              if (value == 'admin_home') onAdminHome?.call();
              if (value == 'sign_out') onSignOut();
            },
            itemBuilder: (context) => [
              if (isAdmin)
                const PopupMenuItem<String>(
                  value: 'admin_home',
                  child: Text('Retour à l’administration'),
                ),
              const PopupMenuItem<String>(
                value: 'sign_out',
                child: Text('Se déconnecter'),
              ),
            ],
            child: Container(
              width: 30 * scale,
              height: 30 * scale,
              decoration: const BoxDecoration(
                color: Color(0xFF202124),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.menu,
                  color: const Color(0xFFE5E5E5), size: 18 * scale),
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryStrip extends StatelessWidget {
  const _HistoryStrip({required this.values});
  final List<double> values;
  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    return SizedBox(
      height: 39 * scale,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: 12 * scale),
        children: [
          for (final value in values.take(7)) ...[
            Center(
              child: Text(
                '${value.toStringAsFixed(2)}x',
                style: TextStyle(
                  color: value < 1.5
                      ? const Color(0xFF55BDF3)
                      : const Color(0xFFAD57EC),
                  fontSize: 12 * scale,
                ),
              ),
            ),
            SizedBox(width: 12 * scale),
          ],
          Center(
            child: Container(
              padding: EdgeInsets.symmetric(
                  horizontal: 11 * scale, vertical: 4 * scale),
              decoration: BoxDecoration(
                color: const Color(0xFF303136),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                'â€¢â€¢â€¢',
                style: TextStyle(color: Color(0xFFB7B7BC), fontSize: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FlightSurface extends StatelessWidget {
  const _FlightSurface({
    required this.progress,
    required this.flightElapsedSeconds,
    required this.exitProgress,
    required this.propellerScaleY,
    required this.countdown,
    required this.waiting,
    required this.flying,
    required this.crashed,
    required this.multiplier,
    required this.playerCount,
    required this.players,
  });
  final double progress;
  final double flightElapsedSeconds;
  final double exitProgress;
  final double propellerScaleY;
  final double countdown;
  final bool waiting;
  final bool flying;
  final bool crashed;
  final double multiplier;
  final int playerCount;
  final List<_BetInfo> players;

  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    return AspectRatio(
      aspectRatio: 1.76,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18 * scale),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final boardSize = Size(
              constraints.maxWidth,
              constraints.maxHeight,
            );
            final planeAnchor = _flightPlanePosition(boardSize, multiplier);
            return Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _FlightPainter(
                      progress: progress,
                      flightElapsedSeconds: flightElapsedSeconds,
                      isFlying: flying || crashed,
                      multiplier: multiplier,
                    ),
                  ),
                ),
                if (flying || crashed)
                  Positioned.fill(
                    child: _FlightAirplane(
                      anchor: planeAnchor,
                      boardSize: boardSize,
                      exitProgress: exitProgress,
                      propellerScaleY: propellerScaleY,
                    ),
                  ),
                if (waiting)
                  Positioned(
                    left: 8 * scale,
                    bottom: 5 * scale,
                    width: MediaQuery.sizeOf(context).width * .35,
                    height: MediaQuery.sizeOf(context).width * .198,
                    child: _AirplaneMark(propellerScaleY: propellerScaleY),
                  ),
                Center(
                  child: waiting
                      ? _PartnerRoundScreen(
                          progress: countdown,
                          propellerScaleY: propellerScaleY,
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (crashed)
                              Text(
                                'FLEW AWAY!',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12 * scale,
                                  letterSpacing: 2 * scale,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            Text(
                              '${multiplier.toStringAsFixed(2)}x',
                              style: TextStyle(
                                color: crashed ? _red : Colors.white,
                                fontSize:
                                    (MediaQuery.sizeOf(context).width * .19)
                                        .clamp(58 * scale, 90 * scale)
                                        .toDouble(),
                                fontWeight: FontWeight.w800,
                                letterSpacing: -3.5 * scale,
                                height: 1.05,
                              ),
                            ),
                          ],
                        ),
                ),
                Positioned(
                  right: 9 * scale,
                  bottom: 9 * scale,
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                        5 * scale, 3 * scale, 11 * scale, 3 * scale),
                    decoration: BoxDecoration(
                      color: const Color(0xDD151518),
                      borderRadius: BorderRadius.circular(24 * scale),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _AvatarStack(players: players, size: 31 * scale),
                        SizedBox(width: 7 * scale),
                        Text(
                          '$playerCount',
                          style: TextStyle(fontSize: 14 * scale),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CashoutNotice {
  const _CashoutNotice({required this.multiplier, required this.amount});

  final double multiplier;
  final double amount;
}

class _CashoutNoticeBanner extends StatelessWidget {
  const _CashoutNoticeBanner({
    required this.notice,
    required this.onDismiss,
  });

  final _CashoutNotice notice;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    return Container(
      height: 48 * scale,
      padding: EdgeInsets.fromLTRB(5 * scale, 3 * scale, 4 * scale, 3 * scale),
      decoration: BoxDecoration(
        color: const Color(0xDC18331F),
        border: Border.all(
          color: const Color(0xFF38A94E),
          width: 1 * scale,
        ),
        borderRadius: BorderRadius.circular(28 * scale),
        boxShadow: [
          BoxShadow(
            color: const Color(0x77000000),
            blurRadius: 8 * scale,
            offset: Offset(0, 2 * scale),
          ),
        ],
      ),
      child: Row(
        children: [
          SizedBox(
            width: 25 * scale,
            height: 25 * scale,
            child: Image.asset(
              'assets/avion.png',
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
            ),
          ),
          SizedBox(width: 4 * scale),
          Expanded(
            flex: 6,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'You have cashed out!',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11 * scale,
                    height: 1.1,
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${notice.multiplier.toStringAsFixed(2)}x',
                  style: TextStyle(
                    fontSize: 17 * scale,
                    height: 1.05,
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: 4 * scale),
          Expanded(
            flex: 4,
            child: Container(
              height: 39 * scale,
              decoration: BoxDecoration(
                color: const Color(0xFF4DBD0B),
                borderRadius: BorderRadius.circular(24 * scale),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(
                    left: 3 * scale,
                    child: Icon(
                      Icons.star_border_rounded,
                      size: 17 * scale,
                      color: const Color(0x99FFFFFF),
                    ),
                  ),
                  Positioned(
                    right: 3 * scale,
                    child: Icon(
                      Icons.star_border_rounded,
                      size: 17 * scale,
                      color: const Color(0x99FFFFFF),
                    ),
                  ),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'Win XAF',
                        style: TextStyle(
                          fontSize: 10 * scale,
                          height: 1,
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _formatMoney(notice.amount),
                          style: TextStyle(
                            fontSize: 17 * scale,
                            height: 1.15,
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 34 * scale,
            height: 40 * scale,
            child: IconButton(
              onPressed: onDismiss,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: 34 * scale,
                height: 40 * scale,
              ),
              splashRadius: 16 * scale,
              icon: Icon(Icons.close, size: 20 * scale, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

class _PartnerRoundScreen extends StatelessWidget {
  const _PartnerRoundScreen({
    required this.progress,
    required this.propellerScaleY,
  });

  final double progress;
  final double propellerScaleY;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final scale = (constraints.maxWidth / 464).clamp(.6, 1.25).toDouble();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 52 * scale,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'UFC',
                      style: TextStyle(
                        color: _red,
                        fontSize: 40 * scale,
                        fontWeight: FontWeight.w900,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    SizedBox(width: 9 * scale),
                    Container(
                      width: 2 * scale,
                      height: 44 * scale,
                      color: Colors.white,
                    ),
                    SizedBox(width: 9 * scale),
                    SizedBox(
                      width: 70 * scale,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 60 * scale,
                            height: 34 * scale,
                            child: _AirplaneMark(
                              propellerScaleY: propellerScaleY,
                            ),
                          ),
                          Text(
                            'Aviator',
                            style: TextStyle(
                              color: _red,
                              fontSize: 18 * scale,
                              height: 1,
                              fontWeight: FontWeight.w900,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 15 * scale),
              Text(
                'OFFICIAL PARTNERS',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16 * scale,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: .2 * scale,
                ),
              ),
              SizedBox(height: 6 * scale),
              SizedBox(
                width: 264 * scale,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8 * scale),
                  child: LinearProgressIndicator(
                    value: 1 - progress,
                    minHeight: 4 * scale,
                    backgroundColor: const Color(0xFF35353A),
                    color: _red,
                  ),
                ),
              ),
              SizedBox(height: 11 * scale),
              Container(
                width: 142 * scale,
                height: 97 * scale,
                padding: EdgeInsets.symmetric(
                  horizontal: 7 * scale,
                  vertical: 6 * scale,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF21300F),
                  border: Border.all(
                    color: const Color(0xFF6EA43A),
                    width: 2 * scale,
                  ),
                  borderRadius: BorderRadius.circular(12 * scale),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.blur_on,
                            color: Colors.white, size: 18 * scale),
                        SizedBox(width: 5 * scale),
                        Text(
                          'SPRIBE',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20 * scale,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 4 * scale),
                    Container(
                      height: 25 * scale,
                      padding: EdgeInsets.symmetric(horizontal: 7 * scale),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: const Color(0xFF6EA43A),
                          width: 1.5 * scale,
                        ),
                        borderRadius: BorderRadius.circular(12 * scale),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Official Game',
                            style: TextStyle(
                              color: const Color(0xFF8BC34A),
                              fontSize: 12 * scale,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(width: 4 * scale),
                          Icon(Icons.check_circle,
                              color: const Color(0xFF42D84C), size: 16 * scale),
                        ],
                      ),
                    ),
                    SizedBox(height: 3 * scale),
                    Text(
                      'Since 2019',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10 * scale,
                        height: 1,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      );
}

Offset _flightPlanePosition(Size size, double multiplier) {
  // The early points come from 2k.mp4; points from 5.90x onward come from
  // ok.mp4. Both sets use the plane's sampled screen position.
  const keys = <(double, double, double)>[
    (1.00, 0.015, 0.940),
    (1.09, 0.152, 0.807),
    (1.19, 0.250, 0.659),
    (1.29, 0.300, 0.537),
    (1.40, 0.406, 0.420),
    (1.52, 0.454, 0.337),
    (1.65, 0.488, 0.280),
    (1.80, 0.511, 0.250),
    (1.95, 0.529, 0.280),
    (2.12, 0.602, 0.498),
    (2.31, 0.656, 0.650),
    (2.51, 0.677, 0.733),
    (2.72, 0.684, 0.759),
    (2.96, 0.672, 0.720),
    (3.22, 0.650, 0.615),
    (3.50, 0.579, 0.446),
    (3.80, 0.527, 0.280),
    (4.13, 0.595, 0.498),
    (4.23, 0.618, 0.554),
    (4.88, 0.722, 0.637),
    (5.30, 0.665, 0.525),
    (5.76, 0.645, 0.460),
    (5.90, 0.659, 0.633),
    (6.41, 0.670, 0.663),
    (6.97, 0.664, 0.641),
    (7.51, 0.645, 0.572),
    (8.23, 0.601, 0.437),
    (9.02, 0.548, 0.241),
    (9.72, 0.589, 0.398),
    (10.56, 0.678, 0.554),
    (11.47, 0.670, 0.637),
    (12.46, 0.689, 0.667),
    (13.54, 0.684, 0.646),
    (14.71, 0.662, 0.572),
    (15.99, 0.601, 0.433),
    (17.23, 0.553, 0.259),
    (18.26, 0.670, 0.534),
    (21.74, 0.600, 0.445),
    (23.62, 0.601, 0.309),
    (24.42, 0.601, 0.309),
  ];
  final boundedMultiplier =
      multiplier.clamp(keys.first.$1, keys.last.$1).toDouble();
  final logMultiplier = math.log(boundedMultiplier);
  var segment = 0;
  while (
      segment < keys.length - 2 && boundedMultiplier > keys[segment + 1].$1) {
    segment++;
  }
  final (m0, x0, y0) = keys[segment];
  final (m1, x1, y1) = keys[segment + 1];
  final (mp, xp, yp) = keys[segment > 0 ? segment - 1 : 0];
  final (mn, xn, yn) =
      keys[segment + 2 < keys.length ? segment + 2 : keys.length - 1];
  final t0 = math.log(m0);
  final t1 = math.log(m1);
  final tp = math.log(mp);
  final tn = math.log(mn);
  final u = ((logMultiplier - t0) / (t1 - t0)).clamp(0.0, 1.0).toDouble();
  final x = _smoothFlightKey(u, t0, t1, xp, x0, x1, xn, tp, tn);
  final y = _smoothFlightKey(u, t0, t1, yp, y0, y1, yn, tp, tn);
  // Keep the supplied transparent logo and its rotating propeller in frame.
  final scale = size.width * .28 / _planeSourceWidth;
  final maxX = size.width - size.width * .013 - _planeRightEdge * scale - 2;
  return Offset(
    (size.width * x).clamp(0.0, maxX).toDouble(),
    size.height * y,
  );
}

double _smoothFlightKey(double u, double t0, double t1, double before,
    double start, double end, double after, double tp, double tn) {
  final m0 = (end - before) / (t1 - tp);
  final m1 = (after - start) / (tn - t0);
  final u2 = u * u;
  final u3 = u2 * u;
  return (2 * u3 - 3 * u2 + 1) * start +
      (u3 - 2 * u2 + u) * m0 * (t1 - t0) +
      (-2 * u3 + 3 * u2) * end +
      (u3 - u2) * m1 * (t1 - t0);
}

class _FlightPainter extends CustomPainter {
  const _FlightPainter({
    required this.progress,
    required this.flightElapsedSeconds,
    required this.isFlying,
    required this.multiplier,
  });
  final double progress;
  final double flightElapsedSeconds;
  final bool isFlying;
  final double multiplier;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFF08090B));
    final plane =
        progress > 0 ? _flightPlanePosition(size, multiplier) : Offset.zero;

    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, const Radius.circular(18)));
    final origin = Offset(0, size.height);
    final maxRadius = math.sqrt(
      size.width * size.width + size.height * size.height,
    );
    // Keep the fan clipped to the playfield's upper-right quarter. The stripe
    // phase wraps by two bands, so the pattern keeps sliding without rotating
    // the whole fan out of view during a long round.
    const fanStart = -math.pi / 2;
    const fanSweep = math.pi / 2;
    const bandCount = 26;
    final bandWidth = fanSweep / bandCount;
    final phase = (-flightElapsedSeconds * _rayDriftRadiansPerSecond)
        .remainder(bandWidth * 2);
    final fan = Path()
      ..moveTo(origin.dx, origin.dy)
      ..lineTo(
        origin.dx + math.cos(fanStart) * maxRadius * 1.7,
        origin.dy + math.sin(fanStart) * maxRadius * 1.7,
      )
      ..lineTo(
        origin.dx + math.cos(fanStart + fanSweep) * maxRadius * 1.7,
        origin.dy + math.sin(fanStart + fanSweep) * maxRadius * 1.7,
      )
      ..close();
    canvas.save();
    canvas.clipPath(fan);
    for (var i = 0; i < bandCount + 2; i++) {
      final angle = fanStart + phase + i * bandWidth;
      final nextAngle = angle + bandWidth;
      final p1 =
          origin + Offset(math.cos(angle), math.sin(angle)) * maxRadius * 1.7;
      final p2 = origin +
          Offset(math.cos(nextAngle), math.sin(nextAngle)) * maxRadius * 1.7;
      final band = Path()
        ..moveTo(origin.dx, origin.dy)
        ..lineTo(p1.dx, p1.dy)
        ..lineTo(p2.dx, p2.dy)
        ..close();
      canvas.drawPath(
        band,
        Paint()
          ..color =
              i.isEven ? const Color(0xFF17171B) : const Color(0xFF050506),
      );
    }
    canvas.restore();

    if (isFlying) {
      final purpleShift = ((math.log(multiplier) - math.log(1.95)) /
              (math.log(2.20) - math.log(1.95)))
          .clamp(0.0, 1.0)
          .toDouble();
      final glowColor = Color.lerp(
        const Color(0xFF38B9FF),
        const Color(0xFFB116E8),
        purpleShift,
      )!;
      final pulse = 1 + .035 * math.sin(progress * math.pi * 48);
      final glowCenter = Offset(
        (plane.dx + size.width * .14).clamp(0.0, size.width).toDouble(),
        (plane.dy - size.height * .12).clamp(0.0, size.height).toDouble(),
      );
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              glowColor.withValues(alpha: .38),
              glowColor.withValues(alpha: .12),
              glowColor.withValues(alpha: 0),
            ],
            stops: const [0, .44, 1],
          ).createShader(
            Rect.fromCircle(
              center: glowCenter,
              radius: size.width * .40 * pulse,
            ),
          ),
      );
    }

    if (isFlying) {
      // End the curve at the rear tip of the plane, not beside it.
      final end = Offset(
        plane.dx + size.width * .28 * (4 / 300),
        plane.dy + size.height * .015,
      );
      final curve = Path()
        ..moveTo(0, size.height)
        ..cubicTo(
          end.dx * .15,
          size.height,
          end.dx * .72,
          end.dy + end.dx * .14,
          end.dx,
          end.dy,
        );
      final area = Path.from(curve)
        ..lineTo(end.dx, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..color = const Color(0xA9A90039)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        curve,
        Paint()
          ..color = _red
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4),
      );
    }
    canvas.restore();
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(18)),
      Paint()
        ..color = const Color(0xFF343438)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _FlightPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.flightElapsedSeconds != flightElapsedSeconds ||
      oldDelegate.isFlying != isFlying ||
      oldDelegate.multiplier != multiplier;
}

class _AirplaneBodyImage extends StatelessWidget {
  const _AirplaneBodyImage({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final fullImageWidth = width / _planeAssetWidthFraction;
    return SizedBox(
      width: width,
      height: height,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: fullImageWidth,
          maxWidth: fullImageWidth,
          minHeight: height,
          maxHeight: height,
          child: Image.asset(
            'assets/avion.png',
            width: fullImageWidth,
            height: height,
            fit: BoxFit.fill,
            filterQuality: FilterQuality.high,
          ),
        ),
      ),
    );
  }
}

class _TwoBladePropeller extends StatefulWidget {
  const _TwoBladePropeller({required this.size, required this.scaleY});

  final double size;
  final double scaleY;

  @override
  State<_TwoBladePropeller> createState() => _TwoBladePropellerState();
}

class _TwoBladePropellerState extends State<_TwoBladePropeller> {
  ui.Image? _logo;
  late final ImageStream _logoStream;
  late final ImageStreamListener _logoListener;

  @override
  void initState() {
    super.initState();
    _logoListener = ImageStreamListener((imageInfo, synchronousCall) {
      if (!mounted) return;
      setState(() => _logo = imageInfo.image);
    });
    _logoStream = const AssetImage('assets/avion.png')
        .resolve(const ImageConfiguration());
    _logoStream.addListener(_logoListener);
  }

  @override
  void dispose() {
    _logoStream.removeListener(_logoListener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: widget.size,
        height: widget.size,
        child: CustomPaint(
          painter: _TwoBladePropellerPainter(
            logo: _logo,
            scaleY: widget.scaleY,
          ),
        ),
      );
}

class _TwoBladePropellerPainter extends CustomPainter {
  const _TwoBladePropellerPainter({required this.logo, required this.scaleY});

  static const _axisInLogo = Offset(1798, 360);
  static const _upperBlade = Rect.fromLTRB(1735, 16, 1885, 323);
  static const _lowerBlade = Rect.fromLTRB(1735, 453, 1890, 810);

  final ui.Image? logo;
  final double scaleY;

  @override
  void paint(Canvas canvas, Size size) {
    final image = logo;
    if (image == null) return;

    final planeScale = size.shortestSide / _planePropellerSize;
    final imageScale = planeScale *
        (_planeSourceWidth / _planeAssetWidthFraction / _planeAssetPixelWidth);
    final center = Offset(size.width / 2, size.height / 2);
    final bladePaint = Paint()..filterQuality = FilterQuality.high;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(_propellerTiltRadians);
    canvas.scale(1, scaleY);
    _drawBlade(canvas, image, _upperBlade, imageScale, bladePaint);
    _drawBlade(canvas, image, _lowerBlade, imageScale, bladePaint);
    canvas.restore();

    final hub = Rect.fromCenter(
      center: center,
      width: size.width * .075,
      height: size.height * .045,
    );
    canvas.drawOval(
      hub,
      Paint()
        ..color = _page
        ..style = PaintingStyle.fill,
    );
    canvas.drawOval(
      hub,
      Paint()
        ..color = _red
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * .006
        ..isAntiAlias = true,
    );
  }

  void _drawBlade(
    Canvas canvas,
    ui.Image image,
    Rect source,
    double imageScale,
    Paint paint,
  ) {
    final destination = Rect.fromLTRB(
      (source.left - _axisInLogo.dx) * imageScale,
      (source.top - _axisInLogo.dy) * imageScale,
      (source.right - _axisInLogo.dx) * imageScale,
      (source.bottom - _axisInLogo.dy) * imageScale,
    );
    canvas.drawImageRect(image, source, destination, paint);
  }

  @override
  bool shouldRepaint(covariant _TwoBladePropellerPainter oldDelegate) =>
      oldDelegate.logo != logo || oldDelegate.scaleY != scaleY;
}

class _FlightAirplane extends StatelessWidget {
  const _FlightAirplane({
    required this.anchor,
    required this.boardSize,
    required this.exitProgress,
    required this.propellerScaleY,
  });

  final Offset anchor;
  final Size boardSize;
  final double exitProgress;
  final double propellerScaleY;

  @override
  Widget build(BuildContext context) {
    final scale = boardSize.width * .28 / _planeSourceWidth;
    final bodyWidth = _planeSourceWidth * scale;
    final bodyHeight = bodyWidth /
        _planeAssetWidthFraction *
        _planeAssetPixelHeight /
        _planeAssetPixelWidth;
    final exitOffset =
        boardSize.width * 1.15 * Curves.easeInCubic.transform(exitProgress);
    final planeLeft =
        anchor.dx + boardSize.width * .013 - 7 * scale + exitOffset;
    final planeTop = anchor.dy + boardSize.height * .015 - 163 * scale;
    final propellerSize = _planePropellerSize * scale;

    return Stack(
      children: [
        Positioned(
          left: planeLeft + _planePropellerCenterX * scale - propellerSize / 2,
          top: planeTop + _planePropellerCenterY * scale - propellerSize / 2,
          width: propellerSize,
          height: propellerSize,
          child: _TwoBladePropeller(
            size: propellerSize,
            scaleY: propellerScaleY,
          ),
        ),
        Positioned(
          left: planeLeft,
          top: planeTop,
          width: bodyWidth,
          height: bodyHeight,
          child: _AirplaneBodyImage(width: bodyWidth, height: bodyHeight),
        ),
      ],
    );
  }
}

class _AirplaneMark extends StatelessWidget {
  const _AirplaneMark({required this.propellerScaleY});

  final double propellerScaleY;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final scale = math.min(
            constraints.maxWidth / (_planeRightEdge + 7),
            constraints.maxHeight / _planeSourceHeight,
          );
          final bodyWidth = _planeSourceWidth * scale;
          final bodyHeight = bodyWidth /
              _planeAssetWidthFraction *
              _planeAssetPixelHeight /
              _planeAssetPixelWidth;
          final propellerSize = _planePropellerSize * scale;
          final left =
              (constraints.maxWidth - (_planeRightEdge + 7) * scale) / 2;
          final top = (constraints.maxHeight - _planeSourceHeight * scale) / 2 +
              (_planeSourceHeight * scale - bodyHeight) / 2;
          return Stack(
            children: [
              Positioned(
                left: left + _planePropellerCenterX * scale - propellerSize / 2,
                top: top + _planePropellerCenterY * scale - propellerSize / 2,
                width: propellerSize,
                height: propellerSize,
                child: _TwoBladePropeller(
                  size: propellerSize,
                  scaleY: propellerScaleY,
                ),
              ),
              Positioned(
                left: left,
                top: top,
                width: bodyWidth,
                height: bodyHeight,
                child: _AirplaneBodyImage(
                  width: bodyWidth,
                  height: bodyHeight,
                ),
              ),
            ],
          );
        },
      );
}

enum _PlayerBetStatus { none, pending, active }

class _BetPanelModel {
  double stake = 50;
  bool autoMode = false;
  bool autoBet = false;
  bool autoCashout = false;
  double autoCashoutTarget = 1.10;
  _PlayerBetStatus status = _PlayerBetStatus.none;
  _BetInfo? ticket;
  bool queuedForNextRound = false;
}

class _BetPanel extends StatefulWidget {
  const _BetPanel({
    super.key,
    required this.model,
    required this.isFlying,
    required this.isCrashed,
    required this.canPlaceBet,
    required this.multiplier,
    required this.onStakeChanged,
    required this.onAutoBetChanged,
    required this.onAutoCashoutChanged,
    required this.onAutoCashoutTargetChanged,
    required this.onPrimaryAction,
  });

  final _BetPanelModel model;
  final bool isFlying;
  final bool isCrashed;
  final bool canPlaceBet;
  final double multiplier;
  final ValueChanged<double> onStakeChanged;
  final ValueChanged<bool> onAutoBetChanged;
  final ValueChanged<bool> onAutoCashoutChanged;
  final ValueChanged<double> onAutoCashoutTargetChanged;
  final VoidCallback onPrimaryAction;

  @override
  State<_BetPanel> createState() => _BetPanelState();
}

class _BetPanelState extends State<_BetPanel> {
  late final TextEditingController _amount;
  late final TextEditingController _target;

  double get _stake => double.tryParse(_amount.text.replaceAll(',', '.')) ?? 0;
  double get _targetMultiplier =>
      double.tryParse(_target.text.replaceAll(',', '.')) ?? 0;

  @override
  void initState() {
    super.initState();
    _amount =
        TextEditingController(text: widget.model.stake.toStringAsFixed(0));
    _target = TextEditingController(
      text: widget.model.autoCashoutTarget.toStringAsFixed(2),
    );
  }

  @override
  void didUpdateWidget(covariant _BetPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model.stake != widget.model.stake &&
        _stake != widget.model.stake) {
      _amount.text = widget.model.stake.toStringAsFixed(2);
    }
    if (oldWidget.model.autoCashoutTarget != widget.model.autoCashoutTarget &&
        _targetMultiplier != widget.model.autoCashoutTarget) {
      _target.text = widget.model.autoCashoutTarget.toStringAsFixed(2);
    }
  }

  void _adjust(double value) {
    final adjusted = value.clamp(0, 100000000).toDouble();
    _amount.text = adjusted.toStringAsFixed(adjusted % 1 == 0 ? 0 : 2);
    widget.onStakeChanged(adjusted);
    setState(() {});
  }

  bool get _actionEnabled {
    switch (widget.model.status) {
      case _PlayerBetStatus.none:
        return widget.canPlaceBet;
      case _PlayerBetStatus.pending:
        return widget.model.queuedForNextRound ||
            (!widget.isFlying && !widget.isCrashed);
      case _PlayerBetStatus.active:
        return widget.isFlying && widget.multiplier < 80.91;
    }
  }

  String get _buttonTitle {
    switch (widget.model.status) {
      case _PlayerBetStatus.none:
        return 'Bet';
      case _PlayerBetStatus.pending:
        return 'Cancel';
      case _PlayerBetStatus.active:
        return 'Cash Out';
    }
  }

  double get _buttonAmount {
    if (widget.model.status == _PlayerBetStatus.active) {
      return widget.model.stake * widget.multiplier;
    }
    return widget.model.stake;
  }

  bool get _showButtonAmount => widget.model.status != _PlayerBetStatus.pending;

  @override
  void dispose() {
    _amount.dispose();
    _target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    final status = widget.model.status;
    final buttonColor = switch (status) {
      _PlayerBetStatus.pending => const Color(0xFFD0001B),
      _PlayerBetStatus.active => const Color(0xFFCF7100),
      _ => _green,
    };
    return Container(
      padding: EdgeInsets.fromLTRB(9 * scale, 8 * scale, 9 * scale, 10 * scale),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(16 * scale),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Spacer(flex: 2),
              Expanded(
                flex: 6,
                child: Container(
                  height: 32 * scale,
                  padding: EdgeInsets.all(2 * scale),
                  decoration: BoxDecoration(
                    color: const Color(0xFF101114),
                    borderRadius: BorderRadius.circular(22 * scale),
                  ),
                  child: Row(
                    children: [
                      _modeButton('Bet', !widget.model.autoMode, () {
                        if (status == _PlayerBetStatus.none) {
                          setState(() => widget.model.autoMode = false);
                        }
                      }, scale),
                      _modeButton('Auto', widget.model.autoMode, () {
                        if (status == _PlayerBetStatus.none) {
                          setState(() => widget.model.autoMode = true);
                        }
                      }, scale),
                    ],
                  ),
                ),
              ),
              const Spacer(flex: 2),
              Icon(
                Icons.remove_circle_outline,
                size: 18 * scale,
                color: Color(0xFF77777E),
              ),
            ],
          ),
          SizedBox(height: 7 * scale),
          Row(
            children: [
              Expanded(
                flex: 8,
                child: Column(
                  children: [
                    Container(
                      height: 38 * scale,
                      padding: EdgeInsets.symmetric(horizontal: 4 * scale),
                      decoration: BoxDecoration(
                        color: const Color(0xFF101114),
                        borderRadius: BorderRadius.circular(24 * scale),
                      ),
                      child: Row(
                        children: [
                          _stepButton('−', () => _adjust(_stake - 10), scale),
                          Expanded(
                            child: TextField(
                              controller: _amount,
                              onChanged: (_) {
                                widget.onStakeChanged(_stake);
                                setState(() {});
                              },
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 16 * scale,
                                fontWeight: FontWeight.w700,
                              ),
                              decoration: const InputDecoration(
                                border: InputBorder.none,
                                isDense: true,
                              ),
                            ),
                          ),
                          _stepButton('+', () => _adjust(_stake + 10), scale),
                        ],
                      ),
                    ),
                    SizedBox(height: 5 * scale),
                    Row(children: [_quick('100', scale), _quick('200', scale)]),
                    SizedBox(height: 4 * scale),
                    Row(children: [
                      _quick('500', scale),
                      _quick('10,000', scale)
                    ]),
                  ],
                ),
              ),
              SizedBox(width: 9 * scale),
              Expanded(
                flex: 11,
                child: SizedBox(
                  height: 88 * scale,
                  child: ElevatedButton(
                    onPressed: _actionEnabled ? widget.onPrimaryAction : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: buttonColor,
                      disabledBackgroundColor:
                          buttonColor.withValues(alpha: .62),
                      foregroundColor: Colors.white,
                      disabledForegroundColor: Colors.white70,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12 * scale),
                        side: BorderSide(
                          color: switch (status) {
                            _PlayerBetStatus.pending => const Color(0xFFFF697B),
                            _PlayerBetStatus.active =>
                              const Color(0xFFFFD6A8),
                            _ => const Color(0xFF9AFF79),
                          },
                          width: status == _PlayerBetStatus.pending ||
                                  status == _PlayerBetStatus.active
                              ? 2
                              : 1,
                        ),
                      ),
                      padding: EdgeInsets.zero,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          _buttonTitle,
                          style: TextStyle(
                            fontSize:
                                (status == _PlayerBetStatus.active ? 22 : 21) *
                                    scale,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        if (_showButtonAmount)
                          Text(
                            '${_formatMoney(_buttonAmount)} XAF',
                            style: TextStyle(
                              fontSize: (status == _PlayerBetStatus.active
                                      ? 21
                                      : 15) *
                                  scale,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (widget.model.autoMode) ...[
            Container(
              margin: EdgeInsets.only(top: 10 * scale),
              padding: EdgeInsets.fromLTRB(8 * scale, 6 * scale, 0, 0),
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: Color(0xFF28292D)),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: _autoOption(
                      'Auto bet',
                      widget.model.autoBet,
                      widget.onAutoBetChanged,
                      scale,
                    ),
                  ),
                  SizedBox(width: 4 * scale),
                  Expanded(
                    flex: 6,
                    child: _autoOption(
                      'Auto Cash Out',
                      widget.model.autoCashout,
                      widget.onAutoCashoutChanged,
                      scale,
                    ),
                  ),
                  SizedBox(width: 4 * scale),
                  SizedBox(
                    width: 82 * scale,
                    height: 32 * scale,
                    child: Container(
                      padding: EdgeInsets.symmetric(horizontal: 6 * scale),
                      decoration: BoxDecoration(
                        color: const Color(0xFF101114),
                        borderRadius: BorderRadius.circular(20 * scale),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _target,
                              textAlign: TextAlign.center,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              style: TextStyle(
                                fontSize: 12 * scale,
                                fontWeight: FontWeight.w700,
                              ),
                              decoration: const InputDecoration(
                                border: InputBorder.none,
                                isDense: true,
                                hintText: '1.10',
                                contentPadding: EdgeInsets.zero,
                              ),
                              onChanged: (_) =>
                                  widget.onAutoCashoutTargetChanged(
                                _targetMultiplier,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: _clearAutoCashoutTarget,
                            child: Icon(
                              Icons.close,
                              size: 15 * scale,
                              color: Color(0xFF77777E),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _clearAutoCashoutTarget() {
    _target.clear();
    widget.onAutoCashoutTargetChanged(0);
  }

  Widget _autoOption(String label, bool value, ValueChanged<bool> onChanged,
          double scale) =>
      Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 11 * scale, color: const Color(0xFFB9B9BE)),
            ),
          ),
          SizedBox(
            width: 38 * scale,
            height: 30 * scale,
            child: Transform.scale(
              scale: .62,
              child: Switch(
                value: value,
                onChanged: onChanged,
                activeThumbColor: _green,
                activeTrackColor: _green.withValues(alpha: .35),
                inactiveThumbColor: const Color(0xFF44464B),
                inactiveTrackColor: const Color(0xFF141518),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ],
      );

  Widget _modeButton(
          String label, bool selected, VoidCallback action, double scale) =>
      Expanded(
        child: GestureDetector(
          onTap: action,
          child: Container(
            alignment: Alignment.center,
            height: 30 * scale,
            decoration: BoxDecoration(
              color: selected ? const Color(0xFF303136) : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : const Color(0xFF92929A),
                fontSize: 12 * scale,
              ),
            ),
          ),
        ),
      );

  Widget _stepButton(String label, VoidCallback action, double scale) =>
      GestureDetector(
        onTap: action,
        child: Container(
          width: 29 * scale,
          height: 29 * scale,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: Color(0xFF292A2F),
            shape: BoxShape.circle,
          ),
          child: Text(
            label,
            style: TextStyle(color: Colors.white70, fontSize: 20 * scale),
          ),
        ),
      );

  Widget _quick(String value, double scale) => Expanded(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 2 * scale),
          child: GestureDetector(
            onTap: () =>
                _adjust(double.tryParse(value.replaceAll(',', '')) ?? 0),
            child: Container(
              height: 22 * scale,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFF101114),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 11 * scale,
                  color: const Color(0xFFAAAAB0),
                ),
              ),
            ),
          ),
        ),
      );
}

class _BetsBoard extends StatelessWidget {
  const _BetsBoard({
    required this.bets,
    required this.previousBets,
    required this.selected,
    required this.onSelect,
    required this.multiplier,
    required this.roundResolved,
    required this.activePlayers,
  });

  final List<_BetInfo> bets;
  final List<_BetInfo> previousBets;
  final String selected;
  final ValueChanged<String> onSelect;
  final double multiplier;
  final bool roundResolved;
  final int activePlayers;

  bool _hasExited(_BetInfo bet, bool previous) =>
      bet.exitAt != null &&
      (previous || roundResolved || bet.exitAt! <= multiplier);

  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    final isPrevious = selected == 'Previous';
    final sourceRows = isPrevious ? previousBets : bets;
    final rows = selected == 'Top'
        ? [...sourceRows]
        : <_BetInfo>[
            ...sourceRows.where((bet) => bet.isPlayer),
            ...sourceRows.where((bet) => !bet.isPlayer),
          ];
    if (selected == 'Top') {
      rows.sort((a, b) => b.win.compareTo(a.win));
    }
    final exited = rows.where((bet) => _hasExited(bet, isPrevious)).toList();
    final wins = exited.fold<double>(0, (sum, bet) => sum + bet.win);
    final participants = rows.length;
    final active = isPrevious ? 0 : activePlayers;
    final progress = participants == 0
        ? 0.0
        : (isPrevious
            ? 1.0
            : ((participants - active) / participants)
                .clamp(0.0, 1.0)
                .toDouble());

    return Container(
      padding: EdgeInsets.fromLTRB(9 * scale, 5 * scale, 9 * scale, 5 * scale),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(17 * scale),
      ),
      child: Column(
        children: [
          Row(
            children: [
              for (final tab in ['All Bets', 'Previous', 'Top'])
                Expanded(
                  child: GestureDetector(
                    onTap: () => onSelect(tab),
                    child: Container(
                      height: 26 * scale,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected == tab
                            ? const Color(0xFF303136)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(20 * scale),
                      ),
                      child: Text(
                        tab,
                        style: TextStyle(
                          fontSize: 11 * scale,
                          color: selected == tab
                              ? Colors.white
                              : const Color(0xFF92929A),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Container(
            margin: EdgeInsets.only(top: 4 * scale, bottom: 5 * scale),
            padding:
                EdgeInsets.fromLTRB(5 * scale, 5 * scale, 5 * scale, 4 * scale),
            decoration: BoxDecoration(
              color: const Color(0xFF101114),
              borderRadius: BorderRadius.circular(16 * scale),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _AvatarStack(
                              players: rows.take(3).toList(), size: 24 * scale),
                          SizedBox(height: 2 * scale),
                          Text(
                            '$active/$participants Bets',
                            style: TextStyle(
                              color: Color(0xFFAAAAAF),
                              fontSize: 10 * scale,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _formatMoney(wins),
                          style: TextStyle(
                            fontSize: 17 * scale,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'Total win XAF',
                          style: TextStyle(
                            color: Color(0xFF87878E),
                            fontSize: 10 * scale,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                SizedBox(height: 4 * scale),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 4 * scale,
                    backgroundColor: const Color(0xFF25262A),
                    color: const Color(0xFF4BAE13),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding:
                EdgeInsets.fromLTRB(7 * scale, 5 * scale, 7 * scale, 5 * scale),
            child: Row(
              children: [
                Expanded(flex: 5, child: Text('Player', style: _tableHeader)),
                Expanded(
                  flex: 3,
                  child: Text('Bet XAF',
                      textAlign: TextAlign.right, style: _tableHeader),
                ),
                Expanded(
                  flex: 1,
                  child: Text('X',
                      textAlign: TextAlign.right, style: _tableHeader),
                ),
                Expanded(
                  flex: 3,
                  child: Text('Win XAF',
                      textAlign: TextAlign.right, style: _tableHeader),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 410 * scale,
            child: ListView.builder(
              primary: false,
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final bet = rows[index];
                return _BetRow(
                  info: bet,
                  cashedOut: _hasExited(bet, isPrevious),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

String _formatMoney(double amount) {
  final fixed = amount.toStringAsFixed(2).split('.');
  final grouped = fixed.first.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (match) => ',',
  );
  return '$grouped.${fixed.last}';
}

const TextStyle _tableHeader = TextStyle(
  color: Color(0xFF797981),
  fontSize: 10,
  fontWeight: FontWeight.w400,
);

class _BetRow extends StatelessWidget {
  const _BetRow({required this.info, required this.cashedOut});

  final _BetInfo info;
  final bool cashedOut;

  @override
  Widget build(BuildContext context) {
    final scale = _layoutScale(context);
    return Container(
      height: 42 * scale,
      margin: EdgeInsets.only(bottom: 4 * scale),
      padding: EdgeInsets.symmetric(horizontal: 7 * scale),
      decoration: BoxDecoration(
        color: cashedOut ? const Color(0xFF20390F) : const Color(0xFF0D0E10),
        borderRadius: BorderRadius.circular(22 * scale),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Row(
              children: [
                _AvatarPicture(
                  url: info.avatarUrl,
                  color: info.avatarColor,
                  size: 30 * scale,
                  borderColor: const Color(0xFF56677C),
                ),
                SizedBox(width: 7 * scale),
                Text(info.name, style: TextStyle(fontSize: 12 * scale)),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              _formatMoney(info.stake),
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12 * scale),
            ),
          ),
          Expanded(
            flex: 1,
            child: Text(
              cashedOut ? '${info.exitAt!.toStringAsFixed(2)}x' : '',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12 * scale,
                color: (info.exitAt ?? 0) < 1.5
                    ? const Color(0xFF55B9F1)
                    : const Color(0xFFA349D2),
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              cashedOut ? _formatMoney(info.win) : '',
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12 * scale),
            ),
          ),
        ],
      ),
    );
  }
}

class _AvatarStack extends StatelessWidget {
  const _AvatarStack({required this.players, this.size = 22});
  final List<_BetInfo> players;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: size *
            (players.isEmpty ? 1 : 1 + (math.min(players.length, 3) - 1) * .58),
        height: size,
        child: Stack(
          children: [
            for (var i = 0; i < math.min(players.length, 3); i++)
              Positioned(
                left: i * size * .58,
                child: _AvatarPicture(
                  url: players[i].avatarUrl,
                  color: players[i].avatarColor,
                  size: size,
                  borderColor: const Color(0xFF59BA68),
                  borderWidth: 1.5,
                ),
              ),
          ],
        ),
      );
}

class _AvatarPicture extends StatelessWidget {
  const _AvatarPicture({
    required this.url,
    required this.color,
    required this.size,
    required this.borderColor,
    this.borderWidth = 1,
  });

  final String url;
  final Color color;
  final double size;
  final Color borderColor;
  final double borderWidth;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(borderWidth),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: borderColor, width: borderWidth),
          color: const Color(0xFF252733),
        ),
        child: ClipOval(
          child: Image.network(
            url,
            width: size,
            height: size,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            errorBuilder: (context, error, stackTrace) => _avatarFallback(),
            loadingBuilder: (context, child, progress) =>
                progress == null ? child : _avatarFallback(),
          ),
        ),
      );

  Widget _avatarFallback() => ColoredBox(
        color: color.withValues(alpha: .38),
        child: Icon(Icons.person, color: color, size: size * .68),
      );
}

class _FairPlayFooter extends StatelessWidget {
  const _FairPlayFooter();
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
        child: Row(
          children: const [
            Icon(Icons.verified_user_outlined,
                size: 14, color: Color(0xFF77777E)),
            SizedBox(width: 6),
            Text(
              'Provably Fair Game',
              style: TextStyle(fontSize: 10, color: Color(0xFF77777E)),
            ),
            Spacer(),
            Text(
              'Powered by ',
              style: TextStyle(fontSize: 10, color: Color(0xFF62636A)),
            ),
            Text(
              'SPRIBE',
              style: TextStyle(
                fontSize: 11,
                color: Color(0xFF9A9BA0),
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      );
}

class _BetInfo {
  _BetInfo({
    required this.avatarColor,
    required this.avatarUrl,
    required this.name,
    required this.stake,
    required this.exitAt,
    this.isPlayer = false,
  });

  final Color avatarColor;
  String avatarUrl;
  final String name;
  final double stake;
  double? exitAt;
  final bool isPlayer;

  double get win => exitAt == null ? 0 : stake * exitAt!;
}
