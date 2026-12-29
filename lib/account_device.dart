import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _deviceIdKey = 'aviator-account-device-id-v1';

Future<String> getAccountDeviceId() async {
  final preferences = await SharedPreferences.getInstance();
  final saved = preferences.getString(_deviceIdKey);
  if (saved != null && RegExp(r'^[a-zA-Z0-9_-]{20,80}$').hasMatch(saved)) {
    return saved;
  }

  final random = Random.secure();
  final id = List<int>.generate(32, (_) => random.nextInt(16))
      .map((digit) => digit.toRadixString(16))
      .join();
  await preferences.setString(_deviceIdKey, id);
  return id;
}

Future<void> registerAccountDevice(SupabaseClient client) async {
  final deviceId = await getAccountDeviceId();
  await client.rpc('register_my_device', params: {
    'p_device_id': deviceId,
    'p_device_label': 'Application mobile',
  });
}

Future<void> unregisterAccountDevice(SupabaseClient client) async {
  final deviceId = await getAccountDeviceId();
  await client.rpc('unregister_my_device', params: {
    'p_device_id': deviceId,
  });
}
