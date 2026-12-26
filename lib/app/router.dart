import 'package:go_router/go_router.dart';

import '../features/capture/presentation/capture_screen.dart';
import '../features/curriculum/presentation/curriculum_library_screen.dart';
import '../features/curriculum/presentation/file_limits_help_screen.dart';
import '../features/dictation/presentation/voice_dictation_screen.dart';
import '../features/documents/presentation/home_screen.dart';
import '../features/review/presentation/review_screen.dart';
import '../features/settings/presentation/about_screen.dart';
import '../features/settings/presentation/help_screen.dart';
import '../features/settings/presentation/settings_screen.dart';

final appRouter = GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/',
      builder: (_, __) => const HomeScreen(),
    ),
    GoRoute(
      path: '/capture',
      builder: (_, __) => const CaptureScreen(),
    ),
    GoRoute(
      path: '/dictate',
      builder: (_, __) => const VoiceDictationScreen(),
    ),
    GoRoute(
      path: '/curriculum',
      builder: (_, __) => const CurriculumLibraryScreen(),
    ),
    GoRoute(
      path: '/curriculum-help',
      builder: (_, __) => const FileLimitsHelpScreen(),
    ),
    GoRoute(
      path: '/review/:id',
      builder: (_, state) => ReviewScreen(
        documentId: state.pathParameters['id'] ?? '',
      ),
    ),
    GoRoute(
      path: '/settings',
      builder: (_, __) => const SettingsScreen(),
    ),
    GoRoute(
      path: '/about',
      builder: (_, __) => const AboutScreen(),
    ),
    GoRoute(
      path: '/help',
      builder: (_, __) => const HelpScreen(),
    ),
  ],
);
