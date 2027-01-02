/// Application router configuration using go_router
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/auth/presentation/login_page.dart';
import '../features/auth/presentation/register_page.dart';
import '../features/auth/presentation/reset_password_page.dart';
import '../features/auth/presentation/shop_inactive_page.dart';
import '../features/auth/domain/auth_service.dart';
import '../features/admin/data/platform_admin_providers.dart';
import '../features/admin/presentation/admin_requests_page.dart';
import '../features/admin/presentation/platform_email_page.dart';
import '../features/admin/presentation/platform_shops_page.dart';
import '../features/admin/presentation/platform_admins_page.dart';
import '../features/admin/presentation/crash_reports_page.dart';
import '../features/admin/presentation/storage_management_page.dart';
import '../features/media/presentation/media_gallery_page.dart';
import '../features/auth/domain/auth_state.dart';
import '../shared/domain/enums.dart';
import '../shared/domain/role_permissions.dart';
import '../features/dashboard/presentation/dashboard_page.dart';
import '../features/appointments/presentation/appointments_list_page.dart';
import '../features/appointments/presentation/appointment_form_page.dart';
import '../features/appointments/presentation/appointment_details_page.dart';
import '../features/clients/presentation/clients_list_page.dart';
import '../features/clients/presentation/client_details_page.dart';
import '../features/clients/presentation/client_form_page.dart';
import '../features/quotes/presentation/quotes_list_page.dart';
import '../features/quotes/presentation/quote_form_page.dart';
import '../features/quotes/presentation/quote_details_page.dart';
import '../features/documents/presentation/documents_list_page.dart';
import '../features/documents/presentation/document_form_page.dart';
import '../features/documents/presentation/document_details_page.dart';
import '../features/settings/presentation/settings_page.dart';
import '../features/settings/presentation/integrations_page.dart';
import '../features/settings/presentation/storefront_settings_page.dart';
import '../features/settings/presentation/linked_spots_page.dart';
import '../features/spots/presentation/public_spot_page.dart';
import '../app/theme/tokens.dart';
import '../features/admin/presentation/user_list_page.dart';
import '../features/admin/presentation/user_form_page.dart';
import '../features/admin/presentation/system_status_page.dart';
import '../features/reports/presentation/stats_overview_page.dart';
import '../features/tools/presentation/tools_hub_page.dart';
import '../features/tools/presentation/pain_estimator_page.dart';
import '../features/tools/presentation/flash_roulette_page.dart';
import '../features/inventory/presentation/inventory_hub_page.dart';
import '../features/communications/presentation/communications_hub_page.dart';
import '../shared/widgets/app_shell.dart';

/// Route paths as constants
abstract final class AppRoutes {
  static const String login = '/login';
  static const String register = '/register';
  static const String registerClaim = '/register/claim';
  static const String resetPassword = '/reset-password';
  static const String shopInactive = '/shop-inactive';
  static const String publicSpot = '/s/:slug';
  static const String adminRequests = '/admin/requests';
  static const String adminShops = '/admin/shops';
  static const String platformAdmins = '/admin/platform-admins';
  static const String platformEmail = '/admin/email';
  static const String crashReports = '/admin/crash-reports';
  static const String adminStorage = '/admin/storage';
  static const String dashboard = '/home';
  static const String appointments = '/calendar';
  static const String clients = '/contacts';
  static const String quotes = '/quotes';
  static const String documents = '/documents';
  static const String media = '/media';
  static const String settings = '/settings';
  static const String settingsIntegrations = '/settings/integrations';
  static const String settingsStorefront = '/settings/storefront';
  static const String settingsSpots = '/settings/spots';
  static const String adminUsers = '/admin/users';
  static const String systemStatus = '/admin/status';
  static const String stats = '/stats';
  static const String tools = '/tools';
  static const String inventory = '/inventory';
  static const String communications = '/communications';
}

/// Global navigation key
final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<NavigatorState> _shellNavigatorKey =
    GlobalKey<NavigatorState>();

/// Router provider for app-wide access
final routerProvider = Provider<GoRouter>((ref) {
  final refreshListenable = _GoRouterRefreshNotifier(ref);

  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: AppRoutes.dashboard,
    debugLogDiagnostics: kDebugMode,
    refreshListenable: refreshListenable,
    routes: [
      // Redirects for legacy and thematic URLs
      GoRoute(
        path: '/dashboard',
        redirect: (context, state) => AppRoutes.dashboard,
      ),
      GoRoute(
        path: '/appointments',
        redirect: (context, state) {
          final subPath = state.uri.path.substring('/appointments'.length);
          return '${AppRoutes.appointments}$subPath';
        },
      ),
      GoRoute(
        path: '/clients',
        redirect: (context, state) {
          final subPath = state.uri.path.substring('/clients'.length);
          return '${AppRoutes.clients}$subPath';
        },
      ),
      GoRoute(
        path: '/altar',
        redirect: (context, state) => AppRoutes.dashboard,
      ),
      GoRoute(
        path: '/rituals',
        redirect: (context, state) {
          final subPath = state.uri.path.substring('/rituals'.length);
          return '${AppRoutes.appointments}$subPath';
        },
      ),
      GoRoute(
        path: '/souls',
        redirect: (context, state) {
          final subPath = state.uri.path.substring('/souls'.length);
          return '${AppRoutes.clients}$subPath';
        },
      ),

      // Login route (outside shell)
      GoRoute(
        path: AppRoutes.login,
        name: 'login',
        builder: (context, state) => const LoginPage(),
      ),

      // Register route (outside shell)
      GoRoute(
        path: AppRoutes.register,
        name: 'register',
        builder: (context, state) => const RegisterPage(),
      ),

      // Claim route (outside shell)
      GoRoute(
        path: AppRoutes.registerClaim,
        name: 'registerClaim',
        builder: (context, state) => const RegisterPage(),
      ),

      // Password recovery route (outside shell)
      GoRoute(
        path: AppRoutes.resetPassword,
        name: 'resetPassword',
        builder: (context, state) => const ResetPasswordPage(),
      ),

      // Suspended / pending-deletion shop lockout screen (outside shell)
      GoRoute(
        path: AppRoutes.shopInactive,
        name: 'shopInactive',
        builder: (context, state) => const ShopInactivePage(),
      ),

      // Public read-only studio / sub-shop / contractor storefront (outside shell)
      GoRoute(
        path: AppRoutes.publicSpot,
        name: 'publicSpot',
        builder: (context, state) => PublicSpotPage(
          slug: state.pathParameters['slug'] ?? '',
        ),
      ),

      // Main app shell with navigation
      ShellRoute(
        navigatorKey: _shellNavigatorKey,
        builder: (context, state, child) => AppShell(child: child),
        routes: [
          GoRoute(
            path: AppRoutes.dashboard,
            name: 'dashboard',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: DashboardPage()),
          ),
          GoRoute(
            path: AppRoutes.appointments,
            name: 'appointments',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: AppointmentsListPage()),
            routes: [
              GoRoute(
                path: 'new',
                builder: (context, state) => AppointmentFormPage(
                  sourceQuoteId: state.uri.queryParameters['quoteId'],
                  initialClientId: state.uri.queryParameters['clientId'],
                ),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => AppointmentDetailsPage(
                  appointmentId: state.pathParameters['id']!,
                ),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) => AppointmentFormPage(
                      appointmentId: state.pathParameters['id'],
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.clients,
            name: 'clients',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: ClientsListPage()),
            routes: [
              GoRoute(
                path: 'new',
                builder: (context, state) =>
                    const ClientFormPage(clientId: null),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) =>
                    ClientDetailsPage(clientId: state.pathParameters['id']!),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) =>
                        ClientFormPage(clientId: state.pathParameters['id']),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.quotes,
            name: 'quotes',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: QuotesListPage()),
            routes: [
              GoRoute(
                path: 'new',
                builder: (context, state) => QuoteFormPage(
                  inquiryId: state.uri.queryParameters['inquiryId'],
                  initialClientId: state.uri.queryParameters['clientId'],
                ),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) =>
                    QuoteDetailsPage(quoteId: state.pathParameters['id']!),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) =>
                        QuoteFormPage(quoteId: state.pathParameters['id']),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.documents,
            name: 'documents',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: DocumentsListPage()),
            routes: [
              GoRoute(
                path: 'new',
                builder: (context, state) {
                  final clientIdStr = state.uri.queryParameters['clientId'];
                  final clientId = int.tryParse(clientIdStr ?? '');
                  return DocumentFormPage(preSelectedClientId: clientId);
                },
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => DocumentDetailsPage(
                  documentId: state.pathParameters['id']!,
                ),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) => DocumentFormPage(
                      documentId: state.pathParameters['id'],
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.media,
            name: 'media',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: MediaGalleryPage()),
          ),
          GoRoute(
            path: AppRoutes.settings,
            name: 'settings',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: SettingsPage()),
            routes: [
              GoRoute(
                path: 'integrations',
                builder: (context, state) =>
                    MediaQuery.sizeOf(context).width >= 900
                        ? const SettingsPage(initialSection: 'integrations')
                        : const IntegrationsPage(),
              ),
              GoRoute(
                path: 'storefront',
                builder: (context, state) =>
                    MediaQuery.sizeOf(context).width >= 900
                        ? const SettingsPage(initialSection: 'storefront')
                        : const StorefrontSettingsPage(),
              ),
              GoRoute(
                path: 'spots',
                builder: (context, state) =>
                    MediaQuery.sizeOf(context).width >= 900
                        ? const SettingsPage(initialSection: 'spots')
                        : const LinkedSpotsPage(),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.adminShops,
            name: 'adminShops',
            builder: (context, state) => const PlatformShopsPage(),
          ),
          GoRoute(
            path: AppRoutes.adminRequests,
            name: 'adminRequests',
            builder: (context, state) => const AdminRequestsPage(),
          ),
          GoRoute(
            path: AppRoutes.platformAdmins,
            name: 'platformAdmins',
            builder: (context, state) => const PlatformAdminsPage(),
          ),
          GoRoute(
            path: AppRoutes.platformEmail,
            name: 'platformEmail',
            builder: (context, state) => const PlatformEmailPage(),
          ),
          GoRoute(
            path: AppRoutes.crashReports,
            name: 'crashReports',
            builder: (context, state) => const CrashReportsPage(),
          ),
          GoRoute(
            path: AppRoutes.adminStorage,
            name: 'adminStorage',
            builder: (context, state) => const StorageManagementPage(),
          ),
          GoRoute(
            path: AppRoutes.adminUsers,
            name: 'adminUsers',
            builder: (context, state) => const UserListPage(),
            routes: [
              GoRoute(
                path: 'new',
                builder: (context, state) => const UserFormPage(),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) =>
                    UserFormPage(userId: state.pathParameters['id']),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.systemStatus,
            name: 'systemStatus',
            builder: (context, state) => const SystemStatusPage(),
          ),
          GoRoute(
            path: AppRoutes.stats,
            name: 'stats',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: StatsOverviewPage()),
          ),
          GoRoute(
            path: AppRoutes.tools,
            name: 'tools',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: ToolsHubPage()),
            routes: [
              GoRoute(
                path: 'pain',
                builder: (context, state) => const PainEstimatorPage(),
              ),
              GoRoute(
                path: 'roulette',
                builder: (context, state) => const FlashRoulettePage(),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.inventory,
            name: 'inventory',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: InventoryHubPage()),
          ),
          GoRoute(
            path: AppRoutes.communications,
            name: 'communications',
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: CommunicationsHubPage()),
          ),
        ],
      ),
    ],

    // Redirect logic using authStateAsync read dynamically
    redirect: (context, state) {
      final authStateAsync = ref.read(authServiceProvider);
      if (authStateAsync.isLoading) {
        return null;
      }

      final authState = authStateAsync.value;
      if (authState == null) {
        return null;
      }

      final isLoggedIn = authState.maybeWhen(
        authenticated: (_) => true,
        orElse: () => false,
      );
      final isRecovery = authState.maybeWhen(
        passwordRecovery: () => true,
        orElse: () => false,
      );

      final isLoginRoute = state.matchedLocation == AppRoutes.login;
      final isRegisterRoute = state.matchedLocation == AppRoutes.register;
      final isRegisterClaimRoute = state.matchedLocation == AppRoutes.registerClaim ||
          state.uri.path == '/register/claim' ||
          state.uri.path == '/register/claim/' ||
          state.matchedLocation.startsWith('/register/claim') ||
          state.uri.path.startsWith('/register/claim');
      final isResetPasswordRoute =
          state.matchedLocation == AppRoutes.resetPassword;
      final isPublicSpotRoute =
          state.matchedLocation == '/s' ||
          state.matchedLocation.startsWith('/s/') ||
          state.uri.path.startsWith('/s/');

      debugPrint('ROUTER REDIRECT: matchedLocation=${state.matchedLocation}, path=${state.uri.path}, isLoggedIn=$isLoggedIn, isRegisterClaimRoute=$isRegisterClaimRoute');

      if (isPublicSpotRoute) {
        return null;
      }
      if (isRecovery) {
        return isResetPasswordRoute ? null : AppRoutes.resetPassword;
      }
      if (!isLoggedIn &&
          !isLoginRoute &&
          !isRegisterRoute &&
          !isRegisterClaimRoute &&
          !isResetPasswordRoute) {
        debugPrint('ROUTER REDIRECT: Redirecting to login because not logged in and not on auth/claim routes');
        return AppRoutes.login;
      }
      if (isLoggedIn &&
          (isLoginRoute ||
              isRegisterRoute ||
              isRegisterClaimRoute ||
              isResetPasswordRoute)) {
        debugPrint('ROUTER REDIRECT: Redirecting to dashboard because logged in');
        return AppRoutes.dashboard;
      }
      final currentUser = authState.maybeWhen(
        authenticated: (user) => user,
        orElse: () => null,
      );
      final isShopInactiveRoute =
          state.matchedLocation == AppRoutes.shopInactive;
      if (isLoggedIn && currentUser != null && currentUser.role != UserRole.su) {
        final orgStatus = ref.read(myOrgStatusProvider).value;
        if (orgStatus != null && orgStatus.isInactive) {
          return isShopInactiveRoute ? null : AppRoutes.shopInactive;
        }
        if (isShopInactiveRoute) {
          return AppRoutes.dashboard;
        }
      } else if (isLoggedIn && isShopInactiveRoute) {
        return AppRoutes.dashboard;
      }
      final isDocumentsRoute =
          state.matchedLocation == AppRoutes.documents ||
          state.matchedLocation.startsWith('${AppRoutes.documents}/');
      if (isLoggedIn &&
          isDocumentsRoute &&
          !RolePermissions.canAccessPrivateDocuments(currentUser)) {
        return AppRoutes.dashboard;
      }
      final loc = state.matchedLocation;
      final isPlatformOnlyRoute =
          loc.startsWith(AppRoutes.adminShops) ||
          loc.startsWith(AppRoutes.adminRequests) ||
          loc.startsWith(AppRoutes.platformAdmins) ||
          loc.startsWith(AppRoutes.platformEmail) ||
          loc.startsWith(AppRoutes.crashReports) ||
          loc.startsWith(AppRoutes.adminStorage);
      if (isLoggedIn &&
          isPlatformOnlyRoute &&
          !RolePermissions.isPlatformSuperAdmin(currentUser)) {
        return AppRoutes.dashboard;
      }
      final isShopAdminRoute =
          loc.startsWith(AppRoutes.adminUsers) ||
          loc.startsWith(AppRoutes.systemStatus);
      if (isLoggedIn &&
          isShopAdminRoute &&
          !RolePermissions.isShopAdmin(currentUser) &&
          !RolePermissions.isPlatformSuperAdmin(currentUser)) {
        return AppRoutes.dashboard;
      }
      return null;
    },
    errorBuilder: (context, state) => Scaffold(
      backgroundColor: InfernalColors.background,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(InfernalSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.explore_off_outlined,
                color: InfernalColors.textMuted,
                size: 48,
              ),
              const SizedBox(height: InfernalSpacing.md),
              const Text(
                'PAGE NOT FOUND',
                style: TextStyle(
                  color: InfernalColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: InfernalSpacing.xs),
              Text(
                'We could not find "${state.uri.path}".',
                textAlign: TextAlign.center,
                style: const TextStyle(color: InfernalColors.textSecondary),
              ),
              const SizedBox(height: InfernalSpacing.lg),
              ElevatedButton(
                onPressed: () => context.go(AppRoutes.dashboard),
                child: const Text('BACK TO HOME'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
});

class _GoRouterRefreshNotifier extends ChangeNotifier {
  _GoRouterRefreshNotifier(Ref ref) {
    ref.listen<AsyncValue<AuthState>>(
      authServiceProvider,
      (_, _) => notifyListeners(),
    );
    ref.listen<AsyncValue<MyOrgStatus?>>(
      myOrgStatusProvider,
      (_, _) => notifyListeners(),
    );
  }
}
