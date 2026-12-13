import 'package:flutter/material.dart';

// App identity (Play Store / bundle id: com.digitalmunshi.app).
const String appName = 'Digital Munshi';

// The only account that sees owner tools (the Projects screen).
const String appOwnerEmail = 'huzaifa.uno@gmail.com';

// Firestore Collections:
final String usersCollection = "users";

/// Invite lookup: userEmails/{lowercased email} -> { uid }. Written only by
/// Cloud Functions; the app can read one exact address at a time.
const String userEmailsCollection = "userEmails";
final String projectsCollection = "projects";
final String ledgersCollection = "ledgers";
final String businessesCollection = "businesses";
final String productsCollection = "products";
final String salesCollection = "sales";

/// Cost and profit per sale, written only by the server (Cloud Function).
const String saleFinancialsCollection = "saleFinancials";

/// Cost price per product, readable only by people allowed to see cost.
const String productCostsCollection = "productCosts";
const String activityCollection = "activity";
final String expensesCollection = "expenses";
final String participantsCollection = 'participants';
const String notificationsCollection = "notifications";
const String eventLedgersCollection = "event_ledgers";
const String eventParticipantsCollection = "event_participants";
const String transactionsCollection = "event_transactions";
const String milestonesCollection = "event_settlement_milestones";

/// Planned payments of Savings Planner events.
const String savingsEntriesCollection = "event_savings_entries";

/// Direct messages: chats/{uidA_uidB}/messages/{id}.
const String chatsCollection = "chats";
const String messagesCollection = "messages";

// Method Channel:
const String methodChannel = "flutter_channel";

// Method Channel Methods:
const String getAppVersionMethod = "getAppVersion";

final List<String> transactionCategories = [
  "Food",
  "Fuel",
  "Service",
  "Account",
  "Salary",
  "Shopping",
  "Medical",
  "Bills",
  "10%",
  "Saving",
  "Loan",
  "Travel",
  "Others",
];

final Map<String, Color> categoryColors = {
  "Food": Colors.blueAccent,
  "Fuel": Colors.orangeAccent,
  "Service": Colors.tealAccent,
  "Account": Colors.purpleAccent,
  "Salary": Colors.greenAccent,
  "Shopping": Colors.pinkAccent,
  "Medical": Colors.redAccent,
  "Bills": Colors.amberAccent,
  "10%": Colors.indigoAccent,
  "Saving": Colors.cyanAccent,
  "Loan": Colors.deepOrangeAccent,
  "Travel": Colors.lightGreenAccent,
  "Others": Colors.grey,
};

/// OAuth "web" client of the Firebase project (from google-services.json,
/// client_type 3). Google Sign-In needs it to issue an ID token Firebase
/// accepts. Not a secret.
const String googleServerClientId =
    "911681711269-u45694etgomnk16t1kp5rupa5he84gtd.apps.googleusercontent.com";
