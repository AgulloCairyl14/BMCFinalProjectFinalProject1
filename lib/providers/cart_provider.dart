
import 'dart:async'; // For StreamSubscription
import 'package:flutter/foundation.dart'; // For ChangeNotifier / debugPrint
import 'package:firebase_auth/firebase_auth.dart'; // For FirebaseAuth
import 'package:cloud_firestore/cloud_firestore.dart'; // For Firestore

// A simple class to hold the data for an item in the cart
class CartItem {
  final String id; // The unique product ID
  final String name;
  final double price;
  int quantity; // Quantity can change, so it's not final

  CartItem({
    required this.id,
    required this.name,
    required this.price,
    this.quantity = 1, // Default to 1 when added
  });

  // A method to convert our CartItem object into a Map
  Map<String, dynamic> toJson() {
    return {'id': id, 'name': name, 'price': price, 'quantity': quantity};
  }

  // A factory constructor to create a CartItem from a Map
  factory CartItem.fromJson(Map<String, dynamic> json) {
    return CartItem(
      id: json['id'],
      name: json['name'],
      price: json['price'],
      quantity: json['quantity'],
    );
  }
}

// The CartProvider class "mixes in" ChangeNotifier
class CartProvider with ChangeNotifier {
  // Private list of items
  List<CartItem> _items = [];

  // Public getter to read the list of items
  List<CartItem> get items => _items;

  // Properties for auth and database
  String? _userId; // Will hold the current user's ID
  StreamSubscription? _authSubscription; // To listen to auth changes

  // Firebase instances
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  // Constructor that listens to authentication changes
  CartProvider() {
    debugPrint('CartProvider initialized');
    // Listen to authentication state changes
    _authSubscription = _auth.authStateChanges().listen((User? user) {
      if (user == null) {
        // User is logged out
        debugPrint('User logged out, clearing cart.');
        _userId = null;
        _items = []; // Clear local cart
      } else {
        // User is logged in
        debugPrint('User logged in: ${user.uid}. Fetching cart...');
        _userId = user.uid;
        _fetchCart(); // Load their cart from Firestore
      }
      // Notify listeners to update UI (e.g., clear cart badge on logout)
      notifyListeners();
    });
  }

  // Subtotal (total price before tax)
  double get subtotal {
    double total = 0.0;
    for (var item in _items) {
      total += (item.price * item.quantity);
    }
    return total;
  }

  // VAT (12% of the subtotal)
  double get vat {
    return subtotal * 0.12;
  }

  // Total price after adding VAT
  double get totalPriceWithVat {
    return subtotal + vat;
  }

  // Item count
  int get itemCount {
    return _items.fold(0, (total, item) => total + item.quantity);
  }

  // Dispose to cancel the auth listener
  @override
  void dispose() {
    _authSubscription?.cancel(); // Cancel the auth listener
    super.dispose();
  }

  // Add an item to the cart
  void addItem(String id, String name, double price, int quantity) {
    // Check if the item is already in the cart
    var index = _items.indexWhere((item) => item.id == id);

    if (index != -1) {
      // If YES, add the new quantity to the existing quantity
      _items[index].quantity += quantity;
    } else {
      // If NO, add the item with the specified quantity
      _items.add(CartItem(
        id: id,
        name: name,
        price: price,
        quantity: quantity, // Use the quantity from the parameter
      ));
    }

    _saveCart(); // Save the updated cart to Firestore
    notifyListeners(); // Notify listeners to update UI
  }

  // Remove an item from the cart
  void removeItem(String id) {
    // Remove the item from the local cart list
    _items.removeWhere((item) => item.id == id);

    // Save the updated cart to Firestore
    _saveCart(); // This will now properly update the Firestore cart after an item is removed.

    // Notify listeners to update the UI
    notifyListeners(); // Tell widgets to rebuild
  }

  // Place an order
  Future<void> placeOrder() async {
    if (_userId == null || _items.isEmpty) {
      throw Exception('Cart is empty or user is not logged in.');
    }

    try {
      final List<Map<String, dynamic>> cartData = _items
          .map((item) => item.toJson())
          .toList();

      // Get all our new calculated values
      final double sub = subtotal;
      final double v = vat;
      final double total = totalPriceWithVat;
      final int count = itemCount;

      // Update the data we save to Firestore
      await _firestore.collection('orders').add({
        'userId': _userId,
        'items': cartData,
        'subtotal': sub, // Subtotal before VAT
        'vat': v, // VAT amount
        'totalPrice': total, // Total price after VAT
        'itemCount': count,
        'status': 'Pending',
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('Error placing order: $e');
      rethrow;
    }
  }

  // Clear the cart
  Future<void> clearCart() async {
    _items = []; // Clear local cart

    // If logged in, clear the Firestore cart as well
    if (_userId != null) {
      try {
        // Set the 'cartItems' field in their cart doc to an empty list
        await _firestore.collection('userCarts').doc(_userId).set({
          'cartItems': [],
        });
        debugPrint('Firestore cart cleared.');
      } catch (e) {
        debugPrint('Error clearing Firestore cart: $e');
      }
    }

    // Notify listeners to update the UI (this will clear the UI)
    notifyListeners();
  }

  // Fetch the user's cart from Firestore
  Future<void> _fetchCart() async {
    if (_userId == null) return; // Not logged in, nothing to fetch

    try {
      // Get the user's specific cart document
      final doc = await _firestore.collection('userCarts').doc(_userId).get();

      if (doc.exists && doc.data()!['cartItems'] != null) {
        // Get the list of items from the document
        final List<dynamic> cartData = doc.data()!['cartItems'];

        // Convert that list of Maps into our List<CartItem>
        _items = cartData.map((item) => CartItem.fromJson(item)).toList();
        debugPrint('Cart fetched successfully: ${_items.length} items');
      } else {
        // The user has no saved cart, start with an empty one
        _items = [];
      }
    } catch (e) {
      debugPrint('Error fetching cart: $e');
      _items = []; // On error, default to an empty cart
    }
    notifyListeners(); // Update the UI
  }

  // Save the current local cart to Firestore
  Future<void> _saveCart() async {
    if (_userId == null) return; // Not logged in, nowhere to save

    try {
      // Convert our List<CartItem> into a List<Map>
      final List<Map<String, dynamic>> cartData = _items
          .map((item) => item.toJson())
          .toList();

      // Find the user's document and set the 'cartItems' field
      await _firestore.collection('userCarts').doc(_userId).set({
        'cartItems': cartData,
      });
      debugPrint('Cart saved to Firestore');
    } catch (e) {
      debugPrint('Error saving cart: $e');
    }
  }
}