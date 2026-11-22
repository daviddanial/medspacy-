// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Amharic (`am`).
class AppLocalizationsAm extends AppLocalizations {
  AppLocalizationsAm([String locale = 'am']) : super(locale);

  @override
  String get appTitle => 'ኦፕሬሽን';

  @override
  String get login => 'ግባ';

  @override
  String get username => 'የተጠቃሚ ስም ወይም ስልክ';

  @override
  String get password => 'የይለፍ ቃል';

  @override
  String get dashboard => 'ዳሽቦርድ';

  @override
  String get upcomingBookings => 'የሚመጡ ቀጠሮዎች';

  @override
  String get completedMoves => 'የተጠናቀቁ ሥራዎች';

  @override
  String get dailyExpenses => 'የቀን ወጪዎች';

  @override
  String get monthlyExpenses => 'የወር ወጪዎች';

  @override
  String get profitLoss => 'ትርፍ እና ኪሳራ';

  @override
  String get today => 'ዛሬ';

  @override
  String get yesterday => 'ትናንት';

  @override
  String get earlier => 'ቀደም ብሎ';

  @override
  String get thisMonth => 'በዚህ ወር';

  @override
  String get nextAppointment => 'ቀጣይ';

  @override
  String get scheduledToday => 'ዛሬ የታቀዱ';

  @override
  String get netProfit => 'የተጣራ ትርፍ';

  @override
  String get netLoss => 'የተጣራ ኪሳራ';

  @override
  String get revenue => 'ገቢ';

  @override
  String get cashReceived => 'የተሰበሰበ ገንዘብ';

  @override
  String get liveMap => 'ቀጥታ ካርታ';

  @override
  String get myJobs => 'የእኔ ሥራዎች';

  @override
  String get startJob => 'ሥራ ጀምር';

  @override
  String get trackingOn => 'ለዚህ ሥራ አካባቢዎ እየተጋራ ነው';

  @override
  String get trackingOff => 'አካባቢ ማጋራት ጠፍቷል';

  @override
  String get trackingNotice =>
      'ሥራ በሚካሄድበት ጊዜ ይህ መተግበሪያ አካባቢዎን ለቢሮው ያጋራል። ሥራው ሲያልቅ ይቆማል።';

  @override
  String pendingSync(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ለውጦች ለመላክ ይጠብቃሉ',
      zero: 'ሁሉም ተልኳል',
    );
    return '$_temp0';
  }

  @override
  String lastSeen(int minutes) {
    return 'ከ$minutes ደቂቃ በፊት ታይቷል';
  }

  @override
  String get etb => 'ብር';
}
