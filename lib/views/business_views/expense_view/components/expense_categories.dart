import 'package:flutter/material.dart';

/// One expense category and its icon.
class ExpenseCategory {
  final String name;
  final IconData icon;
  const ExpenseCategory(this.name, this.icon);
}

/// Every category offered when adding or editing an expense. The expense
/// list uses the same icons. 'Other' takes a free-text description.
const expenseCategories = [
  ExpenseCategory('Tea', Icons.coffee_rounded),
  ExpenseCategory('Guests', Icons.emoji_food_beverage_rounded),
  ExpenseCategory('Electricity', Icons.bolt_rounded),
  ExpenseCategory('Govt Fee', Icons.gavel_rounded),
  ExpenseCategory('Rent', Icons.home_work_rounded),
  ExpenseCategory('Fine', Icons.report_problem_rounded),
  ExpenseCategory('Medical', Icons.medical_services_rounded),
  ExpenseCategory('Tips', Icons.volunteer_activism_rounded),
  ExpenseCategory('Other', Icons.more_horiz_rounded),
];

/// Icon for a stored category (a generic one for unknown categories).
IconData expenseCategoryIcon(String category) =>
    expenseCategories.where((c) => c.name == category).firstOrNull?.icon ??
    Icons.category_rounded;

/// What a list shows for an expense: the description of an 'Other'
/// expense when there is one, else the category.
String expenseTitle(String category, String? note) =>
    category == 'Other' && (note?.trim().isNotEmpty ?? false)
    ? note!.trim()
    : category;
