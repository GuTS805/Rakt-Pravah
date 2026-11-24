import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../admin/admin_auth.dart';
import '../../admin/admin_screens.dart';
import '../../admin/admin_shell.dart';
import '../../admin/screens/admin_analytics_screen.dart';
import '../../admin/screens/admin_availability_screen.dart';
import '../../admin/screens/admin_connections_screen.dart';
import '../../admin/screens/admin_donations_screen.dart';
import '../../admin/screens/admin_hospitals_screen.dart';
import '../../admin/screens/admin_live_map_screen.dart';
import '../../admin/screens/admin_notifications_screen.dart';
import '../../admin/screens/admin_settings_screen.dart';
import '../../admin/screens/admin_verification_screen.dart';
import '../../data/providers.dart';
import '../../features/auth/login_screen.dart';
import '../../features/auth/onboarding_screen.dart';
import '../../features/auth/register_screen.dart';
import '../../features/auth/reset_password_screen.dart';
import '../../features/auth/verify_phone_screen.dart';
import '../../features/coordination/chat_screen.dart';
import '../../features/coordination/coordination_screen.dart';
import '../../features/coordination/live_location_screen.dart';
import '../../features/donate/donate_screen.dart';
import '../../features/donate/donor_settings_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/invitations/invitation_detail_screen.dart';
import '../../features/notifications/notifications_screen.dart';
import '../../features/profile/delete_account_screen.dart';
import '../../features/profile/history_screen.dart';
import '../../features/profile/privacy_screen.dart';
import '../../features/profile/profile_edit_screen.dart';
import '../../features/profile/profile_screen.dart';
import '../../features/profile/secure_account_screen.dart';
import '../../features/profile/settings_screen.dart';
import '../../features/requests/create_request_screen.dart';
import '../../features/requests/request_detail_screen.dart';
import '../../features/requests/requests_screen.dart';
import '../../features/shell/app_shell.dart';
import '../../features/splash/splash_screen.dart';
import 'routes.dart';

final _rootKey = GlobalKey<NavigatorState>();

final routerProvider = Provider<GoRouter>((ref) {
  // On the web, screens opened with push show in the address bar too, so the
  // browser's Back button and a page refresh know which screen is open.
  GoRouter.optionURLReflectsImperativeAPIs = true;
  final authListenable = ValueNotifier(ref.read(authControllerProvider));
  ref.onDispose(authListenable.dispose);
  // Only what the redirect looks at re-runs it. A profile update (a verified
  // phone, a new photo) re-running it mid-navigation would rebuild the screen
  // that is just closing.
  ref.listen(authControllerProvider, (previous, next) {
    if (previous?.status != next.status ||
        previous?.user?.id != next.user?.id ||
        previous?.user?.isAdmin != next.user?.isAdmin) {
      authListenable.value = next;
    }
  });

  return GoRouter(
    navigatorKey: _rootKey,
    initialLocation: Routes.home,
    refreshListenable: authListenable,
    redirect: (context, state) {
      final auth = authListenable.value;
      final loc = state.matchedLocation;
      final isAdmin = auth.user?.isAdmin ?? false;

      switch (auth.status) {
        case AuthStatus.unknown:
          // The app shows the splash screen over every page until sign-in is
          // restored (see RaktPravahApp), so the address stays as it is: a
          // refreshed page comes back where it was, and the browser's Back
          // button has no in-between splash page to get stuck on.
          return null;

        case AuthStatus.unauthenticated:
          // Unauthenticated users can only sign in, register, or reset a
          // forgotten password.
          if (loc == Routes.login ||
              loc == Routes.register ||
              loc == Routes.resetPassword) {
            return null;
          }
          return Routes.login;

        case AuthStatus.needsOnboarding:
          return loc == Routes.onboarding ? null : Routes.onboarding;

        case AuthStatus.authenticated:
          if (isAdmin) {
            // Administrator: Must never be redirected to normal donor/user dashboard.
            // Any attempt to access donor/user routes, auth pages, or access-denied redirects to Admin Dashboard.
            if (loc == Routes.adminNoAccess ||
                loc == Routes.adminLogin ||
                loc == Routes.login ||
                loc == Routes.register ||
                loc == Routes.splash ||
                loc == Routes.onboarding ||
                !loc.startsWith('/admin')) {
              return Routes.adminDashboard;
            }
            return null;
          } else {
            // Standard User: Redirects to User Home Dashboard; never access /admin
            if (loc == Routes.adminNoAccess) {
              return null;
            }
            if (loc.startsWith('/admin')) {
              return Routes.adminNoAccess;
            }
            if (loc == Routes.splash ||
                loc == Routes.login ||
                loc == Routes.register ||
                loc == Routes.resetPassword ||
                loc == Routes.adminLogin ||
                loc == '/sign-in' ||
                loc == Routes.onboarding) {
              return Routes.home;
            }
            return null;
          }
      }
    },
    routes: [
      GoRoute(path: Routes.splash, builder: (_, _) => const SplashScreen()),
      GoRoute(path: Routes.login, builder: (_, _) => const LoginScreen()),
      GoRoute(path: Routes.register, builder: (_, _) => const RegisterScreen()),
      GoRoute(
        path: Routes.resetPassword,
        builder: (_, s) => ResetPasswordScreen(
          email: s.extra is String ? s.extra! as String : '',
        ),
      ),
      GoRoute(
        path: Routes.onboarding,
        builder: (_, _) => const OnboardingScreen(),
      ),

      // ---- Main app shell (4-tab bottom navigation) ----
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(path: Routes.home, builder: (_, _) => const HomeScreen()),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.requests,
                builder: (_, _) => const RequestsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.donate,
                builder: (_, _) => const DonateScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.you,
                builder: (_, _) => const ProfileScreen(),
              ),
            ],
          ),
        ],
      ),

      // ---- Contextual full-screen routes (cover the bottom nav) ----
      GoRoute(
        path: Routes.notifications,
        builder: (_, _) => const NotificationsScreen(),
      ),
      GoRoute(
        path: Routes.createRequest,
        builder: (_, _) => const CreateRequestScreen(),
      ),
      GoRoute(
        path: '/requests/:id',
        builder: (_, s) =>
            RequestDetailScreen(requestId: s.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'coordination',
            builder: (_, s) =>
                CoordinationScreen(requestId: s.pathParameters['id']!),
          ),
          GoRoute(
            path: 'chat',
            builder: (_, s) => ChatScreen(requestId: s.pathParameters['id']!),
          ),
          GoRoute(
            path: 'location',
            builder: (_, s) =>
                LiveLocationScreen(requestId: s.pathParameters['id']!),
          ),
        ],
      ),
      GoRoute(
        path: '/invitations/:id',
        builder: (_, s) =>
            InvitationDetailScreen(invitationId: s.pathParameters['id']!),
      ),
      GoRoute(
        path: Routes.donorSettings,
        builder: (_, _) => const DonorSettingsScreen(),
      ),
      GoRoute(
        path: Routes.profileEdit,
        builder: (_, _) => const ProfileEditScreen(),
      ),
      GoRoute(
        path: Routes.secureAccount,
        builder: (_, _) => const SecureAccountScreen(),
      ),
      GoRoute(
        path: Routes.deleteAccount,
        builder: (_, _) => const DeleteAccountScreen(),
      ),
      GoRoute(
        path: Routes.verifyPhone,
        builder: (_, _) => const VerifyPhoneScreen(),
      ),
      GoRoute(
        path: Routes.requestHistory,
        builder: (_, _) => const HistoryScreen(donations: false),
      ),
      GoRoute(
        path: Routes.donationHistory,
        builder: (_, _) => const HistoryScreen(donations: true),
      ),
      GoRoute(path: Routes.privacy, builder: (_, _) => const PrivacyScreen()),
      GoRoute(path: Routes.settings, builder: (_, _) => const SettingsScreen()),

      // ---- Admin Authentication & Gateways ----
      GoRoute(path: Routes.adminLogin, redirect: (_, _) => Routes.login),
      GoRoute(path: '/sign-in', redirect: (_, _) => Routes.login),
      GoRoute(
        path: Routes.adminNoAccess,
        builder: (_, _) => const AdminNoAccessScreen(),
      ),

      // ---- Admin Shell Route (Operations Console) ----
      ShellRoute(
        builder: (context, state, child) => AdminShell(child: child),
        routes: [
          GoRoute(
            path: Routes.adminDashboard,
            builder: (_, _) => const AdminDashboardScreen(),
          ),
          GoRoute(
            path: Routes.adminUsers,
            builder: (_, _) => const AdminUsersScreen(),
          ),
          GoRoute(
            path: Routes.adminDonors,
            builder: (_, _) => const AdminDonorsScreen(),
          ),
          GoRoute(
            path: Routes.adminVerification,
            builder: (_, _) => const AdminVerificationScreen(),
          ),
          GoRoute(
            path: Routes.adminRequests,
            builder: (_, _) => const AdminRequestsScreen(),
          ),
          GoRoute(
            path: Routes.adminEmergency,
            builder: (_, _) => const AdminEmergencyScreen(),
          ),
          GoRoute(
            path: Routes.adminLiveMap,
            builder: (_, _) => const AdminLiveMapScreen(),
          ),
          GoRoute(
            path: Routes.adminAvailability,
            builder: (_, _) => const AdminAvailabilityScreen(),
          ),
          GoRoute(
            path: Routes.adminDonations,
            builder: (_, _) => const AdminDonationsScreen(),
          ),
          GoRoute(
            path: Routes.adminConnections,
            builder: (_, _) => const AdminConnectionsScreen(),
          ),
          GoRoute(
            path: Routes.adminHospitals,
            builder: (_, _) => const AdminHospitalsScreen(),
          ),
          GoRoute(
            path: Routes.adminAnalytics,
            builder: (_, _) => const AdminAnalyticsScreen(),
          ),
          GoRoute(
            path: Routes.adminNotifications,
            builder: (_, _) => const AdminNotificationsScreen(),
          ),
          GoRoute(
            path: Routes.adminReports,
            builder: (_, _) => const AdminReportsScreen(),
          ),
          GoRoute(
            path: Routes.adminModeration,
            builder: (_, _) => const AdminModerationScreen(),
          ),
          GoRoute(
            path: Routes.adminAudit,
            builder: (_, _) => const AdminAuditScreen(),
          ),
          GoRoute(
            path: Routes.adminHealth,
            builder: (_, _) => const AdminHealthScreen(),
          ),
          GoRoute(
            path: Routes.adminSettings,
            builder: (_, _) => const AdminSettingsScreen(),
          ),
        ],
      ),
    ],
  );
});
