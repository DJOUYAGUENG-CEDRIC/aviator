import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _adminBg = Color(0xFF08090A);
const _adminCard = Color(0xFF17181B);
const _adminRed = Color(0xFFFF1749);
const _adminGreen = Color(0xFF24B514);

class AdminPanel extends StatefulWidget {
  const AdminPanel({
    super.key,
    required this.onOpenGame,
    required this.onBackHome,
    required this.onSignOut,
  });

  final VoidCallback onOpenGame;
  final VoidCallback onBackHome;
  final VoidCallback onSignOut;

  @override
  State<AdminPanel> createState() => _AdminPanelState();
}

class _AdminPanelState extends State<AdminPanel> {
  final _formKey = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _displayName = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _accessDays = TextEditingController(text: '30');
  final _maxDevices = TextEditingController(text: '2');
  final _client = Supabase.instance.client;
  List<Map<String, dynamic>> _players = [];
  bool _loadingPlayers = true;
  bool _creating = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadPlayers();
  }

  @override
  void dispose() {
    _username.dispose();
    _displayName.dispose();
    _email.dispose();
    _password.dispose();
    _accessDays.dispose();
    _maxDevices.dispose();
    super.dispose();
  }

  Future<void> _loadPlayers() async {
    setState(() {
      _loadingPlayers = true;
      _loadError = null;
    });
    try {
      final result = await _client
          .from('profiles')
          .select(
            'id,username,display_name,role,status,access_expires_at,max_devices,created_at',
          )
          .eq('role', 'player')
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _players = List<Map<String, dynamic>>.from(result);
        _loadingPlayers = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingPlayers = false;
        _loadError =
            'Impossible de charger les comptes. Vérifie les migrations et les règles Supabase.';
      });
    }
  }

  int? _readDays(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final days = int.tryParse(trimmed);
    if (days == null || days < 1 || days > 3650) {
      throw const FormatException(
          'Indique un nombre de jours entre 1 et 3650, ou laisse vide pour un accès sans expiration.');
    }
    return days;
  }

  int _readDeviceLimit(String value) {
    final devices = int.tryParse(value.trim());
    if (devices == null || devices < 1 || devices > 10) {
      throw const FormatException('Choisis une limite entre 1 et 10 appareils.');
    }
    return devices;
  }

  Future<void> _createPlayer() async {
    if (_creating || !(_formKey.currentState?.validate() ?? false)) return;
    late final int? days;
    late final int maxDevices;
    try {
      days = _readDays(_accessDays.text);
      maxDevices = _readDeviceLimit(_maxDevices.text);
    } on FormatException catch (error) {
      _showMessage(error.message.toString(), isError: true);
      return;
    }

    setState(() => _creating = true);
    try {
      await _invoke({
        'action': 'create_player',
        'username': _username.text.trim(),
        'display_name': _displayName.text.trim(),
        'email': _email.text.trim(),
        'password': _password.text,
        'access_days': days,
        'max_devices': maxDevices,
      });
      _username.clear();
      _displayName.clear();
      _email.clear();
      _password.clear();
      _accessDays.text = '30';
      _maxDevices.text = '2';
      if (!mounted) return;
      _showMessage(
          'Compte joueur créé. Transmets-lui son adresse e-mail et son mot de passe.');
      await _loadPlayers();
    } catch (error) {
      _showMessage(_operationError(error), isError: true);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _setStatus(Map<String, dynamic> player, String status) async {
    try {
      await _invoke({
        'action': 'set_status',
        'player_id': player['id'],
        'status': status,
      });
      _showMessage(status == 'suspended'
          ? 'Compte joueur bloqué.'
          : 'Compte joueur réactivé.');
      await _loadPlayers();
    } catch (error) {
      _showMessage(_operationError(error), isError: true);
    }
  }

  Future<void> _editExpiry(Map<String, dynamic> player) async {
    final currentExpiry = DateTime.tryParse(
      '${player['access_expires_at'] ?? ''}',
    )?.toLocal();
    final initialDays = currentExpiry == null
        ? ''
        : currentExpiry.isBefore(DateTime.now())
            ? '1'
            : '${currentExpiry.difference(DateTime.now()).inDays.clamp(1, 3650)}';
    final controller = TextEditingController(text: initialDays);
    final formKey = GlobalKey<FormState>();
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _adminCard,
        title: const Text('Durée d’accès'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Jours à partir de maintenant',
              hintText: 'Vide = accès sans expiration',
            ),
            validator: (value) {
              try {
                _readDays(value ?? '');
                return null;
              } on FormatException catch (error) {
                return error.message.toString();
              }
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(context, true);
              }
            },
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    if (save != true || !mounted) {
      controller.dispose();
      return;
    }

    try {
      await _invoke({
        'action': 'set_expiry',
        'player_id': player['id'],
        'access_days': _readDays(controller.text),
      });
      _showMessage('Durée d’accès mise à jour.');
      await _loadPlayers();
    } catch (error) {
      _showMessage(_operationError(error), isError: true);
    } finally {
      controller.dispose();
    }
  }

  Future<void> _editDeviceLimit(Map<String, dynamic> player) async {
    final controller = TextEditingController(
      text: '${player['max_devices'] ?? 2}',
    );
    final formKey = GlobalKey<FormState>();
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _adminCard,
        title: const Text('Limite d’appareils'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Nombre maximal d’appareils',
              helperText: 'De 1 à 10 appareils connectés',
            ),
            validator: (value) {
              try {
                _readDeviceLimit(value ?? '');
                return null;
              } on FormatException catch (error) {
                return error.message.toString();
              }
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(context, true);
              }
            },
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    if (save != true || !mounted) {
      controller.dispose();
      return;
    }
    try {
      final limit = _readDeviceLimit(controller.text);
      await _invoke({
        'action': 'set_device_limit',
        'player_id': player['id'],
        'max_devices': limit,
      });
      _showMessage('Limite d’appareils mise à jour.');
      await _loadPlayers();
    } catch (error) {
      _showMessage(_operationError(error), isError: true);
    } finally {
      controller.dispose();
    }
  }

  Future<void> _invoke(Map<String, dynamic> body) async {
    await _client.functions.invoke('admin-accounts', body: body);
  }

  String _operationError(Object error) {
    if (error is FunctionException) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        return details['error'] as String;
      }
      if (error.status == 404) {
        return 'La fonction admin-accounts n’est pas encore déployée dans Supabase.';
      }
    }
    return 'Opération impossible. Vérifie le déploiement de la fonction admin-accounts et la connexion.';
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        backgroundColor: isError ? const Color(0xFF9D1831) : null,
        duration: const Duration(seconds: 3),
      ));
  }

  String _expiryLabel(dynamic rawValue) {
    if (rawValue == null) return 'Accès sans expiration';
    final date = DateTime.tryParse('$rawValue')?.toLocal();
    if (date == null) return 'Date d’expiration invalide';
    final expired = date.isBefore(DateTime.now());
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '${expired ? 'Expiré' : 'Expire'} le $day/$month/${date.year} à $hour:$minute';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: _adminBg,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Retour à l’accueil',
            onPressed: widget.onBackHome,
            icon: const Icon(Icons.arrow_back),
          ),
          backgroundColor: _adminBg,
          title: const Text('Administration'),
          actions: [
            IconButton(
              tooltip: 'Ouvrir le jeu',
              onPressed: widget.onOpenGame,
              icon: const Icon(Icons.flight_takeoff),
            ),
            IconButton(
              tooltip: 'Se déconnecter',
              onPressed: widget.onSignOut,
              icon: const Icon(Icons.logout),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _loadPlayers,
          color: _adminRed,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
            children: [
              _sectionTitle('Créer un compte joueur'),
              _createPlayerCard(),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(child: _sectionTitle('Comptes joueurs')),
                  IconButton(
                    tooltip: 'Actualiser',
                    onPressed: _loadPlayers,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              _playerList(),
            ],
          ),
        ),
      );

  Widget _sectionTitle(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 0, 9),
        child: Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
      );

  Widget _createPlayerCard() => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _adminCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFF292A2E)),
        ),
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              _adminField(
                _username,
                'Nom d’utilisateur',
                icon: Icons.person_outline,
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (!RegExp(r'^[\p{L}\p{N}_.-]{3,32}$', unicode: true)
                      .hasMatch(text)) {
                    return '3 à 32 caractères : lettres, chiffres, point, tiret ou _.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 10),
              _adminField(
                _displayName,
                'Nom affiché',
                icon: Icons.badge_outlined,
                validator: (value) {
                  final length = value?.trim().length ?? 0;
                  return length < 1 || length > 50
                      ? 'Saisis un nom entre 1 et 50 caractères.'
                      : null;
                },
              ),
              const SizedBox(height: 10),
              _adminField(
                _email,
                'Adresse e-mail de connexion',
                icon: Icons.alternate_email,
                keyboardType: TextInputType.emailAddress,
                validator: (value) =>
                    value == null || !value.trim().contains('@')
                        ? 'Saisis une adresse e-mail valide.'
                        : null,
              ),
              const SizedBox(height: 10),
              _adminField(
                _password,
                'Mot de passe initial',
                icon: Icons.lock_outline,
                obscureText: true,
                validator: (value) => value == null || value.length < 8
                    ? 'Minimum 8 caractères.'
                    : null,
              ),
              const SizedBox(height: 10),
              _adminField(
                _accessDays,
                'Durée d’accès en jours (vide = illimitée)',
                icon: Icons.event_available_outlined,
                keyboardType: TextInputType.number,
                validator: (value) {
                  try {
                    _readDays(value ?? '');
                    return null;
                  } on FormatException catch (error) {
                    return error.message.toString();
                  }
                },
              ),
              const SizedBox(height: 10),
              _adminField(
                _maxDevices,
                'Nombre maximal d’appareils (1 à 10)',
                icon: Icons.devices_outlined,
                keyboardType: TextInputType.number,
                validator: (value) {
                  try {
                    _readDeviceLimit(value ?? '');
                    return null;
                  } on FormatException catch (error) {
                    return error.message.toString();
                  }
                },
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: _creating ? null : _createPlayer,
                  style: FilledButton.styleFrom(
                    backgroundColor: _adminGreen,
                    foregroundColor: Colors.white,
                  ),
                  icon: _creating
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.person_add_alt_1),
                  label: Text(_creating ? 'Création…' : 'Créer le compte'),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _adminField(
    TextEditingController controller,
    String label, {
    required IconData icon,
    TextInputType? keyboardType,
    bool obscureText = false,
    String? Function(String?)? validator,
  }) =>
      TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        obscureText: obscureText,
        validator: validator,
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon, size: 20, color: const Color(0xFF92929A)),
          filled: true,
          fillColor: const Color(0xFF101114),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF2A2B30)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _adminRed, width: 1.3),
          ),
        ),
      );

  Widget _playerList() {
    if (_loadingPlayers) {
      return const Padding(
        padding: EdgeInsets.all(28),
        child: Center(child: CircularProgressIndicator(color: _adminRed)),
      );
    }
    if (_loadError != null) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _adminCard,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(_loadError!, style: const TextStyle(color: Colors.white70)),
      );
    }
    if (_players.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: _adminCard,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Text(
          'Aucun compte joueur pour le moment.',
          style: TextStyle(color: Colors.white70),
        ),
      );
    }
    return Column(
      children: [
        for (final player in _players) _playerCard(player),
      ],
    );
  }

  Widget _playerCard(Map<String, dynamic> player) {
    final suspended = player['status'] == 'suspended';
    final username = '${player['username'] ?? ''}';
    final displayName = '${player['display_name'] ?? username}';
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.fromLTRB(13, 11, 10, 10),
      decoration: BoxDecoration(
        color: _adminCard,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: const Color(0xFF292A2E)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text('@$username',
                        style: const TextStyle(color: Color(0xFFAAAAAF))),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: suspended
                      ? const Color(0xFF4A1822)
                      : const Color(0xFF1D3A19),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(
                  suspended ? 'Bloqué' : 'Actif',
                  style: TextStyle(
                    color: suspended
                        ? const Color(0xFFFF8A9D)
                        : const Color(0xFF91E881),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            _expiryLabel(player['access_expires_at']),
            style: const TextStyle(color: Color(0xFF92929A), fontSize: 12),
          ),
          const SizedBox(height: 3),
          Text(
            'Appareils autorisés : ${player['max_devices'] ?? 2}',
            style: const TextStyle(color: Color(0xFF92929A), fontSize: 12),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                onPressed: () =>
                    _setStatus(player, suspended ? 'active' : 'suspended'),
                icon: Icon(
                  suspended ? Icons.lock_open : Icons.block,
                  size: 16,
                ),
                label: Text(suspended ? 'Réactiver' : 'Bloquer'),
                style: OutlinedButton.styleFrom(
                  foregroundColor:
                      suspended ? Colors.lightGreenAccent : Colors.redAccent,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _editExpiry(player),
                icon: const Icon(Icons.schedule, size: 16),
                label: const Text('Modifier la durée'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _editDeviceLimit(player),
                icon: const Icon(Icons.devices_outlined, size: 16),
                label: const Text('Modifier appareils'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
