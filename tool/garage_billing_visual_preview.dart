import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/core/app_config.dart';
import '../lib/core/localization.dart';
import '../lib/garage/garage_billing_repository.dart';
import '../lib/garage/garage_billing_screen.dart';

void main() {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  binding.ensureSemantics();
  if (!AppConfig.garageBillingEnabled) {
    throw StateError('Garage billing flag is required for the visual test');
  }
  final query = Uri.base.queryParameters;
  AppLocale.language.value = query['language'] ?? 'en';
  final client = SupabaseClient(Uri.base.origin, 'visual-fixture',
    authOptions: const AuthClientOptions(autoRefreshToken: false));
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    home: GarageBillingScreen.forRepository(
      repository: GarageBillingRepository(client),
      workspaceId: '00000000-0000-4000-8000-000000000101',
      country: query['country'],
      canManage: query['scenario'] != 'non-owner',
    ),
  ));
}
