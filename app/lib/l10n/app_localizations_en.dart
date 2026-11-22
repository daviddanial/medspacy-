// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Operations';

  @override
  String get login => 'Sign in';

  @override
  String get username => 'Username or phone';

  @override
  String get password => 'Password';

  @override
  String get dashboard => 'Dashboard';

  @override
  String get upcomingBookings => 'Upcoming Bookings';

  @override
  String get completedMoves => 'Completed Moves';

  @override
  String get dailyExpenses => 'Daily Expenses';

  @override
  String get monthlyExpenses => 'Monthly Expenses';

  @override
  String get profitLoss => 'Profit & Loss';

  @override
  String get today => 'Today';

  @override
  String get yesterday => 'Yesterday';

  @override
  String get earlier => 'Earlier';

  @override
  String get thisMonth => 'This month';

  @override
  String get nextAppointment => 'Next';

  @override
  String get scheduledToday => 'Scheduled today';

  @override
  String get netProfit => 'Net profit';

  @override
  String get netLoss => 'Net loss';

  @override
  String get revenue => 'Revenue';

  @override
  String get cashReceived => 'Cash received';

  @override
  String get liveMap => 'Live map';

  @override
  String get myJobs => 'My jobs';

  @override
  String get startJob => 'Start job';

  @override
  String get trackingOn => 'Location sharing is ON for this job';

  @override
  String get trackingOff => 'Location sharing is OFF';

  @override
  String get trackingNotice =>
      'While a job is active, this app shares your location with the office. Tracking stops when the job ends.';

  @override
  String pendingSync(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count changes waiting to sync',
      one: '1 change waiting to sync',
      zero: 'All changes synced',
    );
    return '$_temp0';
  }

  @override
  String lastSeen(int minutes) {
    return 'Last seen $minutes min ago';
  }

  @override
  String get etb => 'ETB';
}
