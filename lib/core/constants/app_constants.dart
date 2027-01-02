class AppConstants {
  static const String appName = 'Morning Cafe Business Manager';
  static const String shortName = 'Morning Cafe';
  static const String businessLocation = 'Richmo Pizzeria - Suwarapola Branch, Suwarapola, Piliyandala, Sri Lanka';
  static const String appTagline = 'The Home of Hot & Juicy Sausage Buns...';
  static const String defaultCurrency = 'LKR';
  static const String defaultTimezone = 'Asia/Colombo';

  // Payment Terms for Purchases & Supplier Balances
  static const String paymentTermCod = 'cash_on_delivery';
  static const String paymentTermCredit14 = 'credit_14_days';
  static const String paymentTermPaidAdvance = 'paid_advance';

  static const Map<String, String> paymentTermsLabels = {
    paymentTermCod: 'Cash on Delivery',
    paymentTermCredit14: 'Credit (14 Days)',
    paymentTermPaidAdvance: 'Paid (Advance)',
  };

  // Reversal Quick Reasons
  static const List<String> reversalReasons = [
    'Wrong qty',
    'Damaged',
    'Returned',
  ];

  // Ingredient Categories
  static const List<String> ingredientCategories = [
    'Bakery / Savory Buns',
    'Bakery Goods',
    'Certified Branded Meats',
    'Dairy & Eggs',
    'Fresh Produce',
    'Sauces & Condiments',
    'Packaging',
    'Ready-to-Fry Catering',
  ];

  // Default Stall Suppliers (Shantha Bakery is a supplier, never the store)
  static const List<Map<String, String>> defaultSuppliers = [
    {'name': 'Shantha Bakery', 'subtitle': 'Primary Bakery Supplier'},
    {'name': 'Goldi', 'subtitle': 'Certified Branded Sausages'},
    {'name': 'Keells Super', 'subtitle': 'Certified Meats & Pantry'},
    {'name': 'Direct Market', 'subtitle': 'Fresh Produce & Daily Stall Needs'},
  ];

  // Standard Units
  static const List<String> standardUnits = [
    'pieces',
    'pcs',
    'bundle',
    'tub',
    'tubs',
    'slices',
    'bottles',
    'packs',
    'grams',
    'g',
    'kg',
    'ml',
    'litres',
    'leaves',
    'portions',
  ];

  // Expense Categories
  static const List<String> expenseCategories = [
    'Gas / LP Gas',
    'Electricity',
    'Water',
    'Packaging Materials',
    'Cleaning Supplies',
    'Transport / Delivery',
    'Stall Rent / Space',
    'Equipment Maintenance',
    'Marketing',
    'Miscellaneous',
  ];

  // Income Categories
  static const List<String> incomeCategories = [
    'Catering Service',
    'Bulk Advance Order',
    'Event Snack Boxes',
    'Beverage Sales',
    'Delivery Fee Collected',
    'Other Business Income',
  ];

  // Wastage Reasons (End-of-Day Quick Chips + Full List)
  static const List<String> quickWastageReasons = [
    'Leftover',
    'Damaged',
    'Staff Meal',
  ];

  static const List<String> wastageReasons = [
    'Leftover',
    'Damaged',
    'Staff Meal',
    'Spoiled',
    'Preparation Mistake',
    'Other',
  ];
}
