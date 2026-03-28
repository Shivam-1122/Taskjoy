import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:lottie/lottie.dart';
import 'firebase_options.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

// --- User Data Provider for State Management ---
class UserData with ChangeNotifier {
  int coins = 0;
  int level = 0;
  int maxCoinsEver = 0;

  int get maxTarget => (level + 1) * 100;
  double get progressValue => min(coins / maxTarget.toDouble(), 1.0);

  void updateData(int newCoins, int newLevel, int newMaxCoinsEver) {
    coins = newCoins;
    level = newLevel;
    maxCoinsEver = newMaxCoinsEver;
    notifyListeners();
  }
}

// --- Utility Functions ---

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: ".env");
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  runApp(const MyApp());
}

Future<void> saveUserData(int coins, int level, {String? displayName, String? avatar, int? maxCoinsEver}) async {
  try {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      print('No user logged in');
      return;
    }

    final userDoc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();

    String currentDisplayName = userDoc.exists ? (userDoc.data()?['displayName'] ?? 'User-${Random().nextInt(100000)}') : 'User-${Random().nextInt(100000)}';
    String currentAvatar = userDoc.exists ? (userDoc.data()?['avatar'] ?? 'assets/default_avatar.png') : 'assets/default_avatar.png';

    int currentMaxCoinsEver = userDoc.exists ? (userDoc.data()?['maxCoinsEver'] ?? 0) : 0;
    int newMaxCoinsEver = maxCoinsEver ?? max(currentMaxCoinsEver, coins);

    final userEmail = user.email ?? '';
    final adminEmailsRaw = dotenv.env['ADMIN_EMAILS'] ?? '';
    final adminEmails = adminEmailsRaw.split(',').where((e) => e.isNotEmpty).map((e) => e.trim().toLowerCase()).toList();
    final isAdmin = adminEmails.contains(userEmail.toLowerCase());

    final data = {
      'coins': coins,
      'level': level,
      'maxCoinsEver': newMaxCoinsEver,
      'displayName': displayName ?? currentDisplayName,
      'avatar': avatar ?? currentAvatar,
      'email': userEmail,
      'isAdmin': isAdmin,
      'updatedAt': Timestamp.now(),
    };

    await FirebaseFirestore.instance.collection('users').doc(user.uid).set(data, SetOptions(merge: true));

    print('User data saved successfully');
  } catch (e) {
    print('Error saving user data: $e');
    rethrow;
  }
}

Future<void> saveTransaction(String item, int coins, DateTime date, String type) async {
  try {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      print('No user logged in for transaction');
      return;
    }

    await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('transactions')
        .add({
      'item': item,
      'coins': coins,
      'date': Timestamp.fromDate(date),
      'type': type,
    });

    print('Transaction saved: $item');
  } catch (e) {
    print('Error saving transaction: $e');
    rethrow;
  }
}

// --- App Structure ---

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TaskJoy',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: false),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (snapshot.hasData) {
          final user = snapshot.data!;
          if (user.emailVerified) {
            return const MyHomePage();
          } else {
            return const EmailVerificationPage();
          }
        }
        return const LoginPage();
      },
    );
  }
}

// --- Email Verification Page ---

class EmailVerificationPage extends StatefulWidget {
  const EmailVerificationPage({super.key});

  @override
  State<EmailVerificationPage> createState() => _EmailVerificationPageState();
}

class _EmailVerificationPageState extends State<EmailVerificationPage> {
  bool loading = false;
  bool emailSent = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Check email verification status periodically
    _timer = Timer.periodic(const Duration(seconds: 5), (timer) {
      FirebaseAuth.instance.currentUser?.reload();
      if (FirebaseAuth.instance.currentUser?.emailVerified ?? false) {
        timer.cancel();
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const MyHomePage()),
          );
        }
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _sendVerificationEmail() async {
    setState(() => loading = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null && !user.emailVerified) {
        await user.sendEmailVerification();
        setState(() => emailSent = true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Verification email sent!')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to send verification email: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _checkVerification() async {
    setState(() => loading = true);
    try {
      await FirebaseAuth.instance.currentUser?.reload();
      if (FirebaseAuth.instance.currentUser?.emailVerified ?? false) {
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const MyHomePage()),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Email not verified yet. Please check your inbox.')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error checking verification: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade100,
      appBar: AppBar(
        title: const Text('Email Verification'),
        backgroundColor: Colors.indigo.shade600,
        elevation: 12,
      ),
      body: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: screenHeight,
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(screenWidth * 0.05),
              child: Column(
                children: [
                  SizedBox(height: screenHeight * 0.1),
                  const Icon(Icons.mark_email_unread, size: 80, color: Colors.orange),
                  SizedBox(height: screenHeight * 0.05),
                  const Text(
                    'Email Verification Required',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: screenHeight * 0.02),
                  Text(
                    'We sent a verification email to:',
                    style: TextStyle(fontSize: 16, color: Colors.grey.shade700),
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: screenHeight * 0.01),
                  Text(
                    user?.email ?? '',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  const Text(
                    'Please check your email and click the verification link to activate your account.',
                    style: TextStyle(fontSize: 14, color: Colors.grey),
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: screenHeight * 0.07),
                  if (emailSent)
                    const Text(
                      '✅ Verification email sent!',
                      style: TextStyle(fontSize: 16, color: Colors.green, fontWeight: FontWeight.bold),
                    ),
                  SizedBox(height: screenHeight * 0.05),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.indigo.shade600,
                        padding: EdgeInsets.symmetric(vertical: screenHeight * 0.04),
                      ),
                      onPressed: loading ? null : _sendVerificationEmail,
                      child: loading
                          ? const CircularProgressIndicator(color: Colors.white)
                          : const Text('Resend Verification Email'),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.03),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade600,
                        padding: EdgeInsets.symmetric(vertical: screenHeight * 0.04),
                      ),
                      onPressed: loading ? null : _checkVerification,
                      child: loading
                          ? const CircularProgressIndicator(color: Colors.white)
                          : const Text('I\'ve Verified My Email'),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.03),
                  TextButton(
                    onPressed: () {
                      FirebaseAuth.instance.signOut();
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(builder: (_) => const LoginPage()),
                      );
                    },
                    child: const Text('Sign Out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- LoginPage ---

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final emailCtrl = TextEditingController();
  final passCtrl = TextEditingController();
  bool loading = false;

  Future<void> _loginEmail() async {
    if (emailCtrl.text.trim().isEmpty || passCtrl.text.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter email and password')),
        );
      }
      return;
    }

    setState(() => loading = true);
    try {
      final userCredential = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: emailCtrl.text.trim(),
        password: passCtrl.text.trim(),
      );

      if (!mounted) return;

      if (userCredential.user?.emailVerified ?? false) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Login successful!")),
        );
      } else {
        // If email not verified, show verification page
        await userCredential.user?.sendEmailVerification();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please verify your email address. Verification email sent.')),
        );
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const EmailVerificationPage()),
        );
      }
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Login failed')),
      );
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  Future<void> _resetPassword() async {
    if (emailCtrl.text.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter your email address')),
        );
      }
      return;
    }

    setState(() => loading = true);
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: emailCtrl.text.trim());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password reset email sent! Check your inbox.')),
      );
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Failed to send reset email')),
      );
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  @override
  void dispose() {
    emailCtrl.dispose();
    passCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade100,
      appBar: AppBar(
        title: const Text('Sign in'),
        backgroundColor: Colors.indigo.shade600,
        elevation: 12,
        shadowColor: Colors.indigo.shade300,
      ),
      body: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: screenHeight,
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(screenWidth * 0.05),
              child: Column(
                children: [
                  SizedBox(height: screenHeight * 0.1),
                  Image.asset('assets/title.png', height: screenHeight * 0.15),
                  Padding(
                    padding: EdgeInsets.all(screenWidth * 0.02),
                    child: TextField(
                      controller: emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: InputDecoration(
                        labelText: 'Email',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                        filled: true,
                        fillColor: Colors.indigo.shade50,
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.03),
                  Padding(
                    padding: EdgeInsets.all(screenWidth * 0.02),
                    child: TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                        filled: true,
                        fillColor: Colors.indigo.shade50,
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  SizedBox(
                    width: double.infinity,
                    child: Padding(
                      padding: EdgeInsets.all(screenWidth * 0.02),
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.indigo.shade600,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          padding: EdgeInsets.symmetric(vertical: screenHeight * 0.02),
                        ),
                        onPressed: loading ? null : _loginEmail,
                        child: loading
                            ? const CircularProgressIndicator(color: Colors.white)
                            : const Text('Login'),
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.03),
                  TextButton(
                    onPressed: loading ? null : _resetPassword,
                    child: Text('Forgot Password?', style: TextStyle(color: Colors.indigo.shade600)),
                  ),
                  SizedBox(height: screenHeight * 0.03),
                  TextButton(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const SignUpPage()),
                      );
                    },
                    child: Text('Create an account', style: TextStyle(color: Colors.indigo.shade600)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- SignUpPage ---

class SignUpPage extends StatefulWidget {
  const SignUpPage({super.key});
  @override
  State<SignUpPage> createState() => _SignUpPageState();
}

class _SignUpPageState extends State<SignUpPage> {
  final nameCtrl = TextEditingController();
  final emailCtrl = TextEditingController();
  final passCtrl = TextEditingController();
  String selectedAvatar = 'assets/default_avatar.png';
  bool loading = false;

  // Email validation regex pattern
  bool _isValidEmailFormat(String email) {
    final emailRegex = RegExp(
      r'^[a-zA-Z0-9.]+@[a-zA-Z0-9]+\.[a-zA-Z]+',
      caseSensitive: false,
      multiLine: false,
    );
    return emailRegex.hasMatch(email);
  }

  Future<void> _register() async {
    // Basic validation
    if (emailCtrl.text.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter an email address')),
        );
      }
      return;
    }

    // Validate email format
    if (!_isValidEmailFormat(emailCtrl.text.trim())) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a valid email address')),
        );
      }
      return;
    }

    if (passCtrl.text.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a password')),
        );
      }
      return;
    }

    if (passCtrl.text.length < 6) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password must be at least 6 characters long')),
        );
      }
      return;
    }

    setState(() => loading = true);

    try {
      final email = emailCtrl.text.trim();
      final password = passCtrl.text.trim();

      // Create the user account
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );

      // Update display name if provided
      final name = nameCtrl.text.trim();
      if (name.isNotEmpty) {
        await cred.user?.updateDisplayName(name);
      }

      // Send email verification
      await cred.user?.sendEmailVerification();

      // Save user data to Firestore
      await saveUserData(50, 0, displayName: name.isNotEmpty ? name : null, avatar: selectedAvatar, maxCoinsEver: 50);

      if (!mounted) return;

      // Show success message with verification info
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Account Created Successfully!'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.mark_email_read, size: 60, color: Colors.green),
              const SizedBox(height: 16),
              const Text(
                'We have sent a verification email to:',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 8),
              Text(
                email,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              const Text(
                'Please check your email and verify your account to get full access.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context); // Close dialog
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const EmailVerificationPage()),
                );
              },
              child: const Text('OK'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Welcome Bonus! 🎉'),
          content: const Text('You received 50 coins as a welcome bonus!'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );

    } on FirebaseAuthException catch (e) {
      String userMessage = 'Registration failed. Please try again.';

      if (e.code == 'weak-password') {
        userMessage = 'The password is too weak. Please use a stronger password.';
      } else if (e.code == 'email-already-in-use') {
        userMessage = 'An account with this email already exists. Please use a different email or login.';
      } else if (e.code == 'invalid-email') {
        userMessage = 'The email address is not valid. Please check and try again.';
      } else if (e.code == 'operation-not-allowed') {
        userMessage = 'Email/password accounts are not enabled. Please contact support.';
      } else if (e.code == 'network-request-failed') {
        userMessage = 'Network error. Please check your internet connection and try again.';
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userMessage)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('An unexpected error occurred: ${e.toString()}')),
      );
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    emailCtrl.dispose();
    passCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade100,
      appBar: AppBar(
        title: const Text('Create Account'),
        backgroundColor: Colors.indigo.shade600,
        elevation: 12,
        shadowColor: Colors.indigo.shade300,
      ),
      body: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: screenHeight,
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(screenWidth * 0.05),
              child: Column(
                children: [
                  SizedBox(height: screenHeight * 0.05),
                  Image.asset('assets/title.png', height: screenHeight * 0.15),
                  Padding(
                    padding: EdgeInsets.all(screenWidth * 0.02),
                    child: TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: 'Display Name (optional)',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                        filled: true,
                        fillColor: Colors.indigo.shade50,
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.03),
                  Padding(
                    padding: EdgeInsets.all(screenWidth * 0.02),
                    child: TextField(
                      controller: emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: InputDecoration(
                        labelText: 'Email',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                        filled: true,
                        fillColor: Colors.indigo.shade50,
                        hintText: 'your@email.com',
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.03),
                  Padding(
                    padding: EdgeInsets.all(screenWidth * 0.02),
                    child: TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                        filled: true,
                        fillColor: Colors.indigo.shade50,
                        hintText: 'At least 6 characters',
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.03),
                  Text('Select Avatar', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  SizedBox(height: screenHeight * 0.02),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      GestureDetector(
                        onTap: () => setState(() => selectedAvatar = 'assets/boy.png'),
                        child: CircleAvatar(
                          radius: 30,
                          backgroundImage: const AssetImage('assets/boy.png'),
                          backgroundColor: selectedAvatar == 'assets/boy.png' ? Colors.indigo.shade600 : Colors.transparent,
                        ),
                      ),
                      SizedBox(width: screenWidth * 0.05),
                      GestureDetector(
                        onTap: () => setState(() => selectedAvatar = 'assets/woman.png'),
                        child: CircleAvatar(
                          radius: 30,
                          backgroundImage: const AssetImage('assets/woman.png'),
                          backgroundColor: selectedAvatar == 'assets/woman.png' ? Colors.indigo.shade600 : Colors.transparent,
                        ),
                      ),
                      SizedBox(width: screenWidth * 0.05),
                      GestureDetector(
                        onTap: () => setState(() => selectedAvatar = 'assets/default_avatar.png'),
                        child: CircleAvatar(
                          radius: 30,
                          backgroundImage: const AssetImage('assets/default_avatar.png'),
                          backgroundColor: selectedAvatar == 'assets/default_avatar.png' ? Colors.indigo.shade600 : Colors.transparent,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  SizedBox(
                    width: double.infinity,
                    child: Padding(
                      padding: EdgeInsets.all(screenWidth * 0.02),
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.indigo.shade600,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          padding: EdgeInsets.symmetric(vertical: screenHeight * 0.02),
                        ),
                        onPressed: loading ? null : _register,
                        child: loading
                            ? const CircularProgressIndicator(color: Colors.white)
                            : const Text('Create Account'),
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.03),
                  Padding(
                    padding: EdgeInsets.all(screenWidth * 0.02),
                    child: const Text(
                      'Note: We will send a verification email to confirm your email address.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey,
                        fontStyle: FontStyle.italic,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- ProfilePage ---

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final nameCtrl = TextEditingController();
  String avatar = 'assets/default_avatar.png';
  bool loading = false;
  StreamSubscription<DocumentSnapshot>? _userSub;

  // Local state variables
  int _localCoins = 0;
  int _localLevel = 0;
  int _localMaxCoinsEver = 0;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _userSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((snap) {
        if (mounted && snap.exists) {
          final data = snap.data()!;
          setState(() {
            _localCoins = data['coins'] ?? 0;
            _localMaxCoinsEver = data['maxCoinsEver'] ?? _localCoins;
            _localLevel = (_localMaxCoinsEver / 100).floor();
            nameCtrl.text = data['displayName'] ?? 'Anonymous';
            avatar = data['avatar'] ?? 'assets/default_avatar.png';
          });
        }
      }, onError: (e) {
        print('Error in profile stream: $e');
      });
    }
  }

  @override
  void dispose() {
    _userSub?.cancel();
    nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _updateProfile() async {
    setState(() => loading = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await user.updateDisplayName(nameCtrl.text.trim());
        await saveUserData(
          _localCoins,
          _localLevel,
          displayName: nameCtrl.text.trim(),
          avatar: avatar,
          maxCoinsEver: _localMaxCoinsEver,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile updated successfully')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update profile: $e')),
      );
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _changePassword() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Row(children: [Icon(Icons.lock_reset), SizedBox(width: 8), Text('Change Password')]),
        content: const Text('A password reset link will be sent to your email address.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo.shade600),
            child: const Text('Send Reset Link', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (result == true) {
      setState(() => loading = true);
      try {
        final user = FirebaseAuth.instance.currentUser;
        if (user != null && user.email != null) {
          await FirebaseAuth.instance.sendPasswordResetEmail(email: user.email!);
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Password reset email sent!')));
        }
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to send reset email: $e')));
      } finally {
        if (mounted) setState(() => loading = false);
      }
    }
  }

  Future<void> _changeEmail() async {
    final newEmailCtrl = TextEditingController();
    final passwordCtrl = TextEditingController();

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Row(children: [Icon(Icons.email), SizedBox(width: 8), Text('Change Email')]),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: newEmailCtrl,
                  decoration: const InputDecoration(labelText: 'New Email', hintText: 'your@newemail.com'),
                  onChanged: (_) => setDialogState(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: passwordCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Current Password'),
                  onChanged: (_) => setDialogState(() {}),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: newEmailCtrl.text.trim().isNotEmpty && passwordCtrl.text.isNotEmpty
                    ? () => Navigator.pop(context, true)
                    : null,
                style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo.shade600),
                child: const Text('Change Email', style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );

    if (result == true) {
      setState(() => loading = true);
      try {
        final user = FirebaseAuth.instance.currentUser;
        if (user != null && user.email != null) {
          final credential = EmailAuthProvider.credential(email: user.email!, password: passwordCtrl.text);
          await user.reauthenticateWithCredential(credential);
          await user.verifyBeforeUpdateEmail(newEmailCtrl.text.trim());
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Verification email sent!')));
        }
      } on FirebaseAuthException catch (e) {
        String error = 'Failed to change email';
        if (e.code == 'wrong-password') error = 'Incorrect password';
        else if (e.code == 'email-already-in-use') error = 'Email already in use';
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to change email: $e')));
      } finally {
        if (mounted) setState(() => loading = false);
      }
    }
  }

  Future<void> _deleteAccount() async {
    final passwordCtrl = TextEditingController();

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Row(children: [Icon(Icons.warning, color: Colors.red), SizedBox(width: 8), Text('Delete Account')]),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('This action cannot be undone. All data will be permanently deleted.', style: TextStyle(color: Colors.red)),
                const SizedBox(height: 16),
                const Text('Enter your password to confirm:'),
                const SizedBox(height: 12),
                TextField(
                  controller: passwordCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Password'),
                  onChanged: (_) => setDialogState(() {}),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: passwordCtrl.text.isNotEmpty ? () => Navigator.pop(context, true) : null,
                style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade600),
                child: const Text('Delete Account', style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );

    if (result == true) {
      setState(() => loading = true);
      try {
        final user = FirebaseAuth.instance.currentUser;
        final uid = user?.uid;
        if (user != null && user.email != null) {
          // Reauthenticate user
          final credential = EmailAuthProvider.credential(
              email: user.email!,
              password: passwordCtrl.text
          );
          await user.reauthenticateWithCredential(credential);

          // Delete user data from Firestore
          if (uid != null) {
            await FirebaseFirestore.instance.collection('users').doc(uid).delete();

            // Delete all user transactions
            final transactionsSnapshot = await FirebaseFirestore.instance
                .collection('users')
                .doc(uid)
                .collection('transactions')
                .get();

            final batch = FirebaseFirestore.instance.batch();
            for (var doc in transactionsSnapshot.docs) {
              batch.delete(doc.reference);
            }
            await batch.commit();
          }

          // Delete the user account
          await user.delete();

          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Account deleted successfully')));
          Navigator.pushAndRemoveUntil(
              context,
              MaterialPageRoute(builder: (_) => const AuthGate()),
                  (route) => false
          );
        }
      } on FirebaseAuthException catch (e) {
        String error = 'Failed to delete account';
        if (e.code == 'wrong-password') error = 'Incorrect password';
        else if (e.code == 'requires-recent-login') {
          error = 'This operation is sensitive and requires recent authentication. Please log out and log back in.';
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to delete account: $e')));
      } finally {
        if (mounted) setState(() => loading = false);
      }
    }
  }

  void _showAccountSettings() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        builder: (context, scrollController) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.only(topLeft: Radius.circular(20), topRight: Radius.circular(20)),
          ),
          child: SingleChildScrollView(
            controller: scrollController,
            child: SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 16),
                  const Text('Account Settings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.indigo)),
                  const SizedBox(height: 16),
                  _buildSettingsItem(Icons.lock_reset, 'Change Password', 'Reset via email', _changePassword),
                  _buildSettingsItem(Icons.email, 'Change Email', 'Update email address', _changeEmail),
                  _buildSettingsItem(
                    Icons.verified_user,
                    'Verification Status',
                    FirebaseAuth.instance.currentUser?.emailVerified ?? false ? 'Verified ✓' : 'Not verified',
                        () {
                      Navigator.pop(context);
                      if (!(FirebaseAuth.instance.currentUser?.emailVerified ?? false)) {
                        _sendVerificationEmail();
                      }
                    },
                    color: FirebaseAuth.instance.currentUser?.emailVerified ?? false ? Colors.green : Colors.orange,
                  ),
                  const SizedBox(height: 20),
                  const Divider(),
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close', style: TextStyle(fontSize: 16))),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _sendVerificationEmail() async {
    setState(() => loading = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null && !user.emailVerified) {
        await user.sendEmailVerification();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Verification email sent!')));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to send verification email: $e')));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget _buildSettingsItem(IconData icon, String title, String subtitle, VoidCallback onTap, {Color color = Colors.indigo}) {
    return ListTile(
      leading: Container(
        width: 40, height: 40,
        decoration: BoxDecoration(color: color.withOpacity(0.1), borderRadius: BorderRadius.circular(10)),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    final user = FirebaseAuth.instance.currentUser;
    final isEmailVerified = user?.emailVerified ?? false;

    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        elevation: 10,
        shadowColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: Center(child: Image.asset('assets/title.png', height: screenHeight * 0.1)),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: _showAccountSettings,
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.all(screenWidth * 0.05),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: screenHeight * 0.02),
              Stack(
                children: [
                  CircleAvatar(
                    radius: 50,
                    backgroundImage: AssetImage(avatar),
                  ),
                  if (!isEmailVerified)
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(color: Colors.orange, shape: BoxShape.circle),
                        child: const Icon(Icons.warning, size: 20, color: Colors.white),
                      ),
                    ),
                ],
              ),
              SizedBox(height: screenHeight * 0.05),
              const Text('Profile Details', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
              SizedBox(height: screenHeight * 0.03),
              Card(
                color: Colors.indigo.shade100,
                child: Padding(
                  padding: EdgeInsets.all(screenWidth * 0.04),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Text('Email: ${user?.email ?? ''}', style: const TextStyle(fontSize: 16, color: Colors.black87)),
                        const SizedBox(width: 8),
                        Icon(isEmailVerified ? Icons.verified : Icons.warning,
                            color: isEmailVerified ? Colors.green : Colors.orange, size: 16),
                      ]),
                      SizedBox(height: screenHeight * 0.01),
                      Text('Username: ${nameCtrl.text}', style: const TextStyle(fontSize: 16, color: Colors.black87)),
                      SizedBox(height: screenHeight * 0.01),
                      Text('Level: $_localLevel', style: const TextStyle(fontSize: 16, color: Colors.black87)),
                      SizedBox(height: screenHeight * 0.01),
                      Text('Coins: $_localCoins', style: const TextStyle(fontSize: 16, color: Colors.black87)),
                    ],
                  ),
                ),
              ),
              SizedBox(height: screenHeight * 0.05),
              const Text('Settings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
              SizedBox(height: screenHeight * 0.03),
              TextField(
                controller: nameCtrl,
                decoration: InputDecoration(
                  labelText: 'Update Username',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                  filled: true,
                  fillColor: Colors.indigo.shade50,
                ),
              ),
              SizedBox(height: screenHeight * 0.03),
              const Text('Update Avatar', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
              SizedBox(height: screenHeight * 0.03),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  GestureDetector(
                    onTap: () => setState(() => avatar = 'assets/boy.png'),
                    child: CircleAvatar(
                      radius: 30,
                      backgroundImage: const AssetImage('assets/boy.png'),
                      backgroundColor: avatar == 'assets/boy.png' ? Colors.indigo.shade600 : Colors.transparent,
                    ),
                  ),
                  SizedBox(width: screenWidth * 0.05),
                  GestureDetector(
                    onTap: () => setState(() => avatar = 'assets/woman.png'),
                    child: CircleAvatar(
                      radius: 30,
                      backgroundImage: const AssetImage('assets/woman.png'),
                      backgroundColor: avatar == 'assets/woman.png' ? Colors.indigo.shade600 : Colors.transparent,
                    ),
                  ),
                  SizedBox(width: screenWidth * 0.05),
                  GestureDetector(
                    onTap: () => setState(() => avatar = 'assets/default_avatar.png'),
                    child: CircleAvatar(
                      radius: 30,
                      backgroundImage: const AssetImage('assets/default_avatar.png'),
                      backgroundColor: avatar == 'assets/default_avatar.png' ? Colors.indigo.shade600 : Colors.transparent,
                    ),
                  ),
                ],
              ),
              SizedBox(height: screenHeight * 0.05),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.indigo.shade600,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                    padding: EdgeInsets.symmetric(vertical: screenHeight * 0.02),
                  ),
                  onPressed: loading ? null : _updateProfile,
                  child: loading
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text('Update Profile'),
                ),
              ),
              SizedBox(height: screenHeight * 0.03),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade600,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                    padding: EdgeInsets.symmetric(vertical: screenHeight * 0.02),
                  ),
                  onPressed: loading ? null : _deleteAccount,
                  child: const Text('Delete Account'),
                ),
              ),
              SizedBox(height: screenHeight * 0.03),
              StreamBuilder<DocumentSnapshot>(
                stream: FirebaseFirestore.instance.collection('users').doc(user?.uid).snapshots(),
                builder: (context, snapshot) {
                  final isAdmin = (snapshot.data?.data() as Map<String, dynamic>?)?['isAdmin'] ?? false;
                  if (isAdmin) {
                    return SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.purple.shade600,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          padding: EdgeInsets.symmetric(vertical: screenHeight * 0.02),
                        ),
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const AdminDashboardPage())),
                        child: const Text('Admin Dashboard'),
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
              // In your ProfilePage build method, add this button:
              StreamBuilder<DocumentSnapshot>(
                stream: FirebaseFirestore.instance.collection('users').doc(user?.uid).snapshots(),
                builder: (context, snapshot) {
                  final isAdmin = (snapshot.data?.data() as Map<String, dynamic>?)?['isAdmin'] ?? false;
                  if (isAdmin) {
                    return SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.purple,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          padding: EdgeInsets.symmetric(vertical: screenHeight * 0.02),
                        ),
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const AdminChatDashboard())),
                        child: const Text('Admin Chat Dashboard'),
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// --- MyHomePage (Main Dashboard) ---

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key});

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  String avatar = 'assets/default_avatar.png';
  int _selectedIndex = 0;
  StreamSubscription<DocumentSnapshot>? _userSub;

  // Local state variables
  int _localCoins = 0;
  int _localLevel = 0;
  int _localMaxCoinsEver = 0;
  int get _localMaxTarget => (_localLevel + 1) * 100;
  double get _localProgressValue => min(_localCoins / _localMaxTarget.toDouble(), 1.0);

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _userSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((snap) {
        if (mounted && snap.exists) {
          final data = snap.data()!;
          setState(() {
            _localCoins = data['coins'] ?? 0;
            _localMaxCoinsEver = data['maxCoinsEver'] ?? _localCoins;
            _localLevel = (_localMaxCoinsEver / 100).floor();
            avatar = data['avatar'] ?? 'assets/default_avatar.png';
          });
        }
      }, onError: (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error fetching user data: $e')),
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _userSub?.cancel();
    super.dispose();
  }

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
    if (_selectedIndex == 1) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const RewardPage()));
    } else if (_selectedIndex == 2) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const LeaderboardPage()));
    }
  }

  Future<void> _watchAdAndEarn() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    setState(() => _localCoins += 10);

    try {
      await saveUserData(_localCoins, _localLevel, maxCoinsEver: _localMaxCoinsEver);
      await saveTransaction('Watch Ad', 10, DateTime.now(), 'earned');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('+10 coins earned from watching ad!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving coins: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        elevation: 10,
        shadowColor: Colors.indigo.shade600,
        leading: Builder(builder: (context) {
          return IconButton(
            icon: const Icon(Icons.menu, size: 30),
            onPressed: () => Scaffold.of(context).openDrawer(),
          );
        }),
        title: Center(child: Image.asset('assets/title.png', height: screenHeight * 0.1)),
        actions: [
          IconButton(
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (context) => const ProfilePage()));
            },
            icon: CircleAvatar(
              backgroundImage: AssetImage(avatar),
            ),
          ),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        items: const <BottomNavigationBarItem>[
          BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
          BottomNavigationBarItem(icon: Icon(Icons.payment), label: 'Rewards'),
          BottomNavigationBarItem(icon: Icon(Icons.leaderboard), label: 'Leaderboard'),
        ],
        currentIndex: _selectedIndex,
        onTap: _onItemTapped,
        selectedItemColor: Colors.indigo.shade600,
        backgroundColor: Colors.indigo.shade300,
        elevation: 20,
      ),
      drawer: Drawer(
        backgroundColor: Colors.black54,
        elevation: 20,
        shadowColor: Colors.indigo,
        child: Column(
          children: [
            SizedBox(height: screenHeight * 0.05),
            Center(child: Image.asset('assets/title.png', height: screenHeight * 0.12)),
            Expanded(
              child: ListView(
                children: [
                  _drawerItem(Icons.message_outlined, 'Chat with us', () {Navigator.push(context, MaterialPageRoute(builder: (context) => const ChatSupportPage()));}),
                  _drawerItem(Icons.play_arrow, 'Watch Ad & Earn', _watchAdAndEarn),
                  _drawerItem(Icons.info, 'About Us', () {Navigator.push(context, MaterialPageRoute(builder: (context) => const AboutUsPage()));}),
                  _drawerItem(Icons.logout, 'Logout', () async {
                    await FirebaseAuth.instance.signOut();
                    if (context.mounted) {
                      Navigator.pushAndRemoveUntil(
                        context,
                        MaterialPageRoute(builder: (_) => const AuthGate()),
                            (route) => false,
                      );
                    }
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(screenWidth * 0.08, screenHeight * 0.05, screenWidth * 0.02, screenHeight * 0.02),
              child: const Text('Your Progress',
                  style: TextStyle(fontSize: 35, fontWeight: FontWeight.w800)),
            ),
            _statsCard(screenWidth),
            SizedBox(height: screenHeight * 0.06),
            Center(
              child: Container(
                width: screenWidth * 0.9,
                height: screenHeight * 0.16,
                decoration: const BoxDecoration(
                  color: Colors.black12,
                  borderRadius: BorderRadius.all(Radius.circular(15)),
                ),
                child: _progressCard(),
              ),
            ),
            SizedBox(height: screenHeight * 0.06),
            Center(
              child: ElevatedButton.icon(
                icon: const Icon(Icons.gamepad, size: 32),
                label: const Text('Play Games', style: TextStyle(fontSize: 24)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green,
                  padding: EdgeInsets.symmetric(horizontal: screenWidth * 0.1, vertical: screenHeight * 0.025),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                ),
                onPressed: () {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const GamesSelectionPage()));
                },
              ),
            ),
            SizedBox(height: screenHeight * 0.05),
          ],
        ),
      ),
    );
  }

  Widget _drawerItem(IconData icon, String text, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: ListTile(
        leading: Icon(icon, color: Colors.white),
        title: Text(text,
            style: const TextStyle(color: Colors.white, fontSize: 20)),
        onTap: onTap,
      ),
    );
  }

  Widget _statsCard(double screenWidth) {
    return Padding(
      padding: const EdgeInsets.all(3.0),
      child: Center(
        child: Container(
          width: screenWidth * 0.9,
          height: screenWidth * 0.5,
          decoration: BoxDecoration(
            color: Colors.black12,
            borderRadius: const BorderRadius.all(Radius.circular(15)),
            border: BorderDirectional(
              bottom: BorderSide(color: Colors.indigo.shade600, width: 8),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Row(
              children: [
                _statItem('assets/thunder.png', '$_localLevel', 'Level'),
                Container(height: 150, width: 3, color: Colors.white),
                _statItem('assets/coin.png', '$_localCoins', 'Coins'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _statItem(String assetPath, String value, String label) {
    return Expanded(
      child: Column(
        children: [
          Expanded(child: Image.asset(assetPath, height: 30)),
          Text(value,
              style: const TextStyle(
                  fontSize: 30, fontWeight: FontWeight.w900, color: Colors.white)),
          Text(label,
              style: TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w900,
                  color: Colors.blueGrey.shade100)),
        ],
      ),
    );
  }

  Widget _progressCard() {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Text('Level $_localLevel progress',
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white)),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
            child: SizedBox(
              width: double.infinity,
              height: 10,
              child: LinearProgressIndicator(
                value: _localProgressValue,
                backgroundColor: Colors.grey.shade200,
                valueColor: const AlwaysStoppedAnimation(Color(0xFF4B49AD)),
                borderRadius: BorderRadius.circular(5),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Text('$_localCoins of $_localMaxTarget Coins to next Level',
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w600, color: Colors.indigo)),
          ),
        ],
      ),
    );
  }
}

// ADD THIS NEW CLASS
class GamesSelectionPage extends StatelessWidget {
  const GamesSelectionPage({super.key});

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        title: const Text('Select Game'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(builder: (_) => const MyHomePage()),
                (route) => false,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(screenWidth * 0.05),
        child: Column(
          children: [
            _buildGameCard(
              'Scribble',
              'Draw and guess words with friends',
              Icons.draw,
              Colors.blue,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MultiplayerLobbyPage())),
            ),
            SizedBox(height: screenHeight * 0.025),
            _buildGameCard(
              '4-in-a-Row',
              'Connect four pieces to win',
              Icons.gamepad,
              Colors.green,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => ConnectFourLobbyPage())),
            ),
            SizedBox(height: screenHeight * 0.025),
            _buildGameCard(
              'Memory Match',
              'Test your memory with card matching',
              Icons.memory,
              Colors.orange,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => MemoryMatchGame())),
            ),
            SizedBox(height: screenHeight * 0.025),
            _buildGameCard(
              'Snake Game',
              'Classic snake adventure',
              Icons.smart_toy,
              Colors.red,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => SnakeGame())),
            ),
            SizedBox(height: screenHeight * 0.025),
            _buildGameCard(
              'Number Puzzle',
              'Slide and arrange numbers',
              Icons.extension_outlined,
              Colors.teal,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => NumberPuzzleGame())),
            ),
            // Add this line with the other _buildGameCard calls
            SizedBox(height: screenHeight * 0.025),
            _buildGameCard(
              'Super Dash',
              'Run, jump and avoid obstacles',
              Icons.directions_run,
              Colors.deepPurple,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SuperDashGame())),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGameCard(String title, String description, IconData icon, Color color, VoidCallback onTap) {
    return Card(
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [color.withOpacity(0.1), color.withOpacity(0.3)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: ListTile(
          leading: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: color.withOpacity(0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 30),
          ),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          subtitle: Text(description, style: TextStyle(color: Colors.grey.shade700)),
          trailing: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withOpacity(0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.play_arrow, color: color),
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}

// --- NEW MULTIPLAYER LOBBY ---

class MultiplayerLobbyPage extends StatefulWidget {
  const MultiplayerLobbyPage({super.key});

  @override
  State<MultiplayerLobbyPage> createState() => _MultiplayerLobbyPageState();
}

class _MultiplayerLobbyPageState extends State<MultiplayerLobbyPage> {
  String avatar = 'assets/default_avatar.png';
  StreamSubscription<DocumentSnapshot>? _userSub;
  bool loading = false;

  // Local state variables
  int _localCoins = 0;
  int _localLevel = 0;
  int _localMaxCoinsEver = 0;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _userSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((snap) {
        if (mounted && snap.exists) {
          final data = snap.data()!;
          setState(() {
            _localCoins = data['coins'] ?? 0;
            _localMaxCoinsEver = data['maxCoinsEver'] ?? _localCoins;
            _localLevel = (_localMaxCoinsEver / 100).floor();
            avatar = data['avatar'] ?? 'assets/default_avatar.png';
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _userSub?.cancel();
    super.dispose();
  }

  Future<void> _findRandomMatch() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please log in to play multiplayer.')),
        );
      }
      return;
    }

    setState(() => loading = true);

    try {
      // Check for existing waiting players
      final waitingGames = await FirebaseFirestore.instance
          .collection('games')
          .where('state', isEqualTo: 'waiting')
          .where('gameType', isEqualTo: 'scribble')
          .limit(1)
          .get();

      String gameId;

      if (waitingGames.docs.isNotEmpty) {
        // Join existing game
        final existingGame = waitingGames.docs.first;
        gameId = existingGame.id;
        final players = List<String>.from(existingGame['players'] ?? []);

        if (!players.contains(user.uid)) {
          await FirebaseFirestore.instance.collection('games').doc(gameId).update({
            'players': FieldValue.arrayUnion([user.uid]),
            'state': 'lobby',
            'scores.${user.uid}': 0,
          });
        }
      } else {
        // Create new waiting game
        int shortId;
        bool idExists;
        do {
          shortId = 100000 + Random().nextInt(900000);
          final gameDoc = await FirebaseFirestore.instance.collection('games').doc(shortId.toString()).get();
          idExists = gameDoc.exists;
        } while (idExists);

        gameId = shortId.toString();

        await FirebaseFirestore.instance.collection('games').doc(gameId).set({
          'host': user.uid,
          'players': [user.uid],
          'state': 'waiting',
          'gameType': 'scribble',
          'createdAt': FieldValue.serverTimestamp(),
          'scores': {user.uid: 0},
        });
      }

      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => GamePage(gameId: gameId)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to find match: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        elevation: 10,
        shadowColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, size: 30),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Multiplayer Lobby', style: TextStyle(color: Colors.white)),
        actions: [
          IconButton(
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (context) => const ProfilePage()));
            },
            icon: CircleAvatar(
              backgroundImage: AssetImage(avatar),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: screenHeight,
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(screenWidth * 0.05),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.people_alt, size: 100, color: Colors.indigo),
                  SizedBox(height: screenHeight * 0.05),
                  const Text(
                    'Multiplayer Scribble',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  SizedBox(height: screenHeight * 0.025),
                  const Text(
                    'Play with random players worldwide!\nDraw and guess words to earn coins.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, color: Colors.white70),
                  ),
                  SizedBox(height: screenHeight * 0.1),
                  SizedBox(
                    width: double.infinity,
                    height: screenHeight * 0.08,
                    child: ElevatedButton(
                      onPressed: loading ? null : _findRandomMatch,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.indigo.shade600,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                      ),
                      child: loading
                          ? const CircularProgressIndicator(color: Colors.white)
                          : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.search),
                          SizedBox(width: 10),
                          Text('Find Random Match', style: TextStyle(fontSize: 18)),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  const Text(
                    '🎮 Match players randomly\n🏆 Earn coins for winning\n🎨 Draw and guess fun words',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: Colors.white70),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- UPDATED CHAT SUPPORT PAGE ---

class ChatSupportPage extends StatefulWidget {
  const ChatSupportPage({super.key});

  @override
  State<ChatSupportPage> createState() => _ChatSupportPageState();
}

class _ChatSupportPageState extends State<ChatSupportPage> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<Map<String, dynamic>> _suggestedQuestions = [
    {
      'question': 'How do I redeem my coins?',
      'answer': 'Go to the Rewards page, select the gift card you want, and follow the redemption process. Rewards are delivered within 7 days.',
    },
    {
      'question': 'Why is my reward pending?',
      'answer': 'Rewards typically take 7 days to process. Our team verifies each request manually to ensure security.',
    },
    {
      'question': 'How can I earn more coins?',
      'answer': 'Play games, win matches, refer friends, and complete daily challenges to earn more coins!',
    },
  ];

  String get _currentUserId => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _markMessagesAsRead();
      _scrollToBottom();
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _markMessagesAsRead() async {
    if (_currentUserId.isEmpty) return;

    try {
      final unreadMessages = await FirebaseFirestore.instance
          .collection('support_chats')
          .where('userId', isEqualTo: _currentUserId)
          .where('isUser', isEqualTo: false)
          .where('isRead', isEqualTo: false)
          .get();

      final batch = FirebaseFirestore.instance.batch();
      for (final doc in unreadMessages.docs) {
        batch.update(doc.reference, {'isRead': true});
      }
      if (unreadMessages.docs.isNotEmpty) {
        await batch.commit();
      }
    } catch (e) {
      print('Error marking messages as read: $e');
    }
  }

  Future<void> _sendMessage(String message, {bool isSuggested = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || message.isEmpty) return;

    try {
      // Save user message to Firebase
      await FirebaseFirestore.instance.collection('support_chats').add({
        'userId': user.uid,
        'message': message,
        'isUser': true,
        'senderName': user.displayName ?? 'You',
        'timestamp': Timestamp.now(),
        'isRead': true, // User messages are always read by admin
      });

      _messageController.clear();

      // Auto-reply for suggested questions
      if (isSuggested) {
        final question = _suggestedQuestions.firstWhere(
              (q) => q['question'] == message,
          orElse: () => {},
        );

        if (question.isNotEmpty) {
          await _sendAutoReply(question['answer'] as String);
        }
      } else {
        // Standard reply for custom messages
        await _sendAutoReply('Thank you for your message. Our support team will get back to you within 48 hours.');
      }

      // Scroll to bottom after sending message
      _scrollToBottom();
    } catch (e) {
      print('Error sending message: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to send message: $e')),
        );
      }
    }
  }

  Future<void> _sendAutoReply(String reply) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      await Future.delayed(const Duration(seconds: 1));

      await FirebaseFirestore.instance.collection('support_chats').add({
        'userId': user.uid,
        'message': reply,
        'isUser': false,
        'senderName': 'Support Team',
        'timestamp': Timestamp.now(),
        'isRead': false, // Admin replies start as unread
      });

    } catch (e) {
      print('Error sending auto-reply: $e');
    }
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Widget _buildMessageBubble(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    final message = data['message'] as String? ?? 'No message';
    final isUser = data['isUser'] as bool? ?? true;
    final senderName = data['senderName'] as String? ?? 'Unknown';
    final timestamp = data['timestamp'] != null
        ? (data['timestamp'] as Timestamp).toDate()
        : DateTime.now();

    // Safe handling of isRead field with default value
    final isRead = data.containsKey('isRead') ? (data['isRead'] as bool? ?? true) : true;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          if (!isUser)
            Stack(
              children: [
                const CircleAvatar(
                  radius: 16,
                  backgroundColor: Colors.indigo,
                  child: Icon(Icons.support_agent, size: 16, color: Colors.white),
                ),
                if (!isRead)
                  Positioned(
                    top: 0,
                    right: 0,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: const BoxDecoration(
                        color: Colors.green,
                        shape: BoxShape.circle,
                        border: Border.fromBorderSide(BorderSide(color: Colors.white, width: 2)),
                      ),
                    ),
                  ),
              ],
            ),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isUser ? Colors.indigo.shade600 : Colors.white,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(12),
                  topRight: const Radius.circular(12),
                  bottomLeft: isUser ? const Radius.circular(12) : const Radius.circular(4),
                  bottomRight: isUser ? const Radius.circular(4) : const Radius.circular(12),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.grey.withOpacity(0.3),
                    blurRadius: 2,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    senderName,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: isUser ? Colors.white70 : Colors.grey.shade600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    message,
                    style: TextStyle(
                      color: isUser ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _formatTime(timestamp),
                    style: TextStyle(
                      fontSize: 10,
                      color: isUser ? Colors.white60 : Colors.grey.shade500,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (isUser)
            const CircleAvatar(
              radius: 16,
              backgroundColor: Colors.amber,
              child: Icon(Icons.person, size: 16, color: Colors.white),
            ),
        ],
      ),
    );
  }

  String _formatTime(DateTime date) {
    return '${date.hour}:${date.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade100,
      appBar: AppBar(
        title: const Text('Chat Support'),
        backgroundColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Column(
        children: [
          // Suggested Questions
          Container(
            height: screenHeight * 0.15,
            padding: const EdgeInsets.all(12),
            color: Colors.indigo.shade50,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Quick Questions:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: _suggestedQuestions.map((q) =>
                        Padding(
                          padding: const EdgeInsets.only(right: 8.0),
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.indigo,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                            ),
                            onPressed: () => _sendMessage(q['question'], isSuggested: true),
                            child: Text(
                              q['question'],
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        )
                    ).toList(),
                  ),
                ),
              ],
            ),
          ),

          // Messages with StreamBuilder for real-time updates
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('support_chats')
                  .where('userId', isEqualTo: _currentUserId)
                  .orderBy('timestamp', descending: false)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }

                if (snapshot.hasError) {
                  print('Stream error: ${snapshot.error}');
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error, color: Colors.red, size: 48),
                        const SizedBox(height: 16),
                        Text(
                          'Error loading messages',
                          style: TextStyle(color: Colors.grey.shade700),
                        ),
                        const SizedBox(height: 8),
                        ElevatedButton(
                          onPressed: () => setState(() {}),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  );
                }

                if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                  return const Center(
                    child: Text(
                      'No messages yet. Start a conversation!',
                      style: TextStyle(color: Colors.grey),
                    ),
                  );
                }

                final messages = snapshot.data!.docs;

                // Mark messages as read when viewed and scroll to bottom
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _markMessagesAsRead();
                  _scrollToBottom();
                });

                return ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(16),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    return _buildMessageBubble(messages[index]);
                  },
                );
              },
            ),
          ),

          // Message Input
          Container(
            padding: const EdgeInsets.all(8),
            color: Colors.white,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _messageController,
                    decoration: const InputDecoration(
                      hintText: 'Type your message...',
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    onSubmitted: (value) => _sendMessage(value),
                  ),
                ),
                const SizedBox(width: 8),
                CircleAvatar(
                  backgroundColor: Colors.indigo.shade600,
                  child: IconButton(
                    icon: const Icon(Icons.send, color: Colors.white),
                    onPressed: () => _sendMessage(_messageController.text),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// --- UPDATED ADMIN CHAT DASHBOARD ---

class AdminChatDashboard extends StatefulWidget {
  const AdminChatDashboard({super.key});

  @override
  State<AdminChatDashboard> createState() => _AdminChatDashboardState();
}

class _AdminChatDashboardState extends State<AdminChatDashboard> {
  final Map<String, TextEditingController> _replyControllers = {};
  String? _selectedUserId;
  final Map<String, ScrollController> _scrollControllers = {};

  @override
  void dispose() {
    _replyControllers.values.forEach((controller) => controller.dispose());
    _scrollControllers.values.forEach((controller) => controller.dispose());
    super.dispose();
  }

  Future<void> _sendReply(String userId, String message) async {
    if (message.isEmpty) return;

    try {
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .get();

      final userName = userDoc.exists ? (userDoc.data()?['displayName'] ?? 'User') : 'User';

      await FirebaseFirestore.instance.collection('support_chats').add({
        'userId': userId,
        'message': message,
        'isUser': false,
        'senderName': 'Admin',
        'timestamp': Timestamp.now(),
        'isRead': false, // Mark as unread for user
      });

      // Clear the controller
      _replyControllers[userId]?.clear();

      // Scroll to bottom
      _scrollToBottom(userId);


    } catch (e) {
      print('Error sending reply: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to send reply: $e')),
        );
      }
    }
  }

  Future<void> _markMessagesAsRead(String userId) async {
    try {
      final userMessages = await FirebaseFirestore.instance
          .collection('support_chats')
          .where('userId', isEqualTo: userId)
          .where('isUser', isEqualTo: true)
          .where('isRead', isEqualTo: false)
          .get();

      final batch = FirebaseFirestore.instance.batch();
      for (final doc in userMessages.docs) {
        batch.update(doc.reference, {'isRead': true});
      }
      if (userMessages.docs.isNotEmpty) {
        await batch.commit();
      }
    } catch (e) {
      print('Error marking messages as read: $e');
    }
  }

  void _scrollToBottom(String userId) {
    final controller = _scrollControllers[userId];
    if (controller != null && controller.hasClients) {
      controller.animateTo(
        controller.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Widget _buildUserList() {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('support_chats')
          .orderBy('timestamp', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.error, color: Colors.red, size: 48),
                const SizedBox(height: 16),
                Text('Error: ${snapshot.error}'),
              ],
            ),
          );
        }

        // Get unique users and their latest messages
        final userMap = <String, Map<String, dynamic>>{};
        final unreadCountMap = <String, int>{};

        for (final doc in snapshot.data!.docs) {
          try {
            final data = doc.data() as Map<String, dynamic>;
            final userId = data['userId'] as String? ?? 'unknown';
            final isUserMessage = data['isUser'] as bool? ?? true;

            // Safe handling of isRead field
            final isRead = data.containsKey('isRead')
                ? (data['isRead'] as bool? ?? true)
                : true;

            // Count unread user messages
            if (isUserMessage && !isRead) {
              unreadCountMap[userId] = (unreadCountMap[userId] ?? 0) + 1;
            }

            // Store latest message for each user
            if (!userMap.containsKey(userId)) {
              userMap[userId] = {
                'latestMessage': data['message'] as String? ?? 'No message',
                'timestamp': data['timestamp'] as Timestamp? ?? Timestamp.now(),
                'userId': userId,
              };
            }
          } catch (e) {
            print('Error processing document: $e');
            continue;
          }
        }

        final users = userMap.values.toList()
          ..sort((a, b) => (b['timestamp'] as Timestamp).compareTo(a['timestamp'] as Timestamp));

        if (users.isEmpty) {
          return const Center(
            child: Text(
              'No support chats yet',
              style: TextStyle(fontSize: 16, color: Colors.grey),
            ),
          );
        }

        return ListView.builder(
          itemCount: users.length,
          itemBuilder: (context, index) {
            final user = users[index];
            final userId = user['userId'] as String;
            final latestMessage = user['latestMessage'] as String;
            final unreadCount = unreadCountMap[userId] ?? 0;
            final timestamp = (user['timestamp'] as Timestamp).toDate();

            return FutureBuilder<DocumentSnapshot>(
              future: FirebaseFirestore.instance.collection('users').doc(userId).get(),
              builder: (context, userSnapshot) {
                final userName = userSnapshot.hasData && userSnapshot.data!.exists
                    ? (userSnapshot.data!.data() as Map<String, dynamic>)['displayName'] ?? 'Unknown User'
                    : 'Unknown User';

                final userEmail = userSnapshot.hasData && userSnapshot.data!.exists
                    ? (userSnapshot.data!.data() as Map<String, dynamic>)['email'] ?? 'No Email'
                    : 'No Email';

                return Card(
                  margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  color: _selectedUserId == userId ? Colors.indigo.shade50 : Colors.white,
                  child: ListTile(
                    leading: Stack(
                      children: [
                        CircleAvatar(
                          backgroundColor: Colors.indigo.shade100,
                          child: const Icon(Icons.person, color: Colors.indigo),
                        ),
                        if (unreadCount > 0)
                          Positioned(
                            top: 0,
                            right: 0,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: const BoxDecoration(
                                color: Colors.green,
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                unreadCount > 9 ? '9+' : unreadCount.toString(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    title: Text(userName),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          latestMessage.length > 50
                              ? '${latestMessage.substring(0, 50)}...'
                              : latestMessage,
                          style: TextStyle(
                            color: unreadCount > 0 ? Colors.indigo.shade800 : Colors.grey.shade700,
                            fontWeight: unreadCount > 0 ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                        Text(
                          _formatDateTime(timestamp),
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                    trailing: const Icon(Icons.chat_bubble_outline),
                    onTap: () {
                      setState(() {
                        _selectedUserId = userId;
                      });
                      _markMessagesAsRead(userId);
                      // Initialize scroll controller for this user
                      if (!_scrollControllers.containsKey(userId)) {
                        _scrollControllers[userId] = ScrollController();
                      }
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        _scrollToBottom(userId);
                      });
                    },
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildChatView(String userId) {
    if (!_replyControllers.containsKey(userId)) {
      _replyControllers[userId] = TextEditingController();
    }
    if (!_scrollControllers.containsKey(userId)) {
      _scrollControllers[userId] = ScrollController();
    }

    return Column(
      children: [
        // Chat header
        Container(
          padding: const EdgeInsets.all(16),
          color: Colors.indigo.shade100,
          child: FutureBuilder<DocumentSnapshot>(
            future: FirebaseFirestore.instance.collection('users').doc(userId).get(),
            builder: (context, snapshot) {
              final userName = snapshot.hasData && snapshot.data!.exists
                  ? (snapshot.data!.data() as Map<String, dynamic>)['displayName'] ?? 'Unknown User'
                  : 'Unknown User';
              final userEmail = snapshot.hasData && snapshot.data!.exists
                  ? (snapshot.data!.data() as Map<String, dynamic>)['email'] ?? 'No Email'
                  : 'No Email';

              return Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => setState(() => _selectedUserId = null),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(
                    backgroundColor: Colors.indigo.shade100,
                    child: const Icon(Icons.person, color: Colors.indigo),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          userName,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        Text(
                          userEmail,
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),

        // Messages
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance
                .collection('support_chats')
                .where('userId', isEqualTo: userId)
                .orderBy('timestamp', descending: false)
                .snapshots(),
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              if (snapshot.hasError) {
                return Center(
                  child: Text('Error: ${snapshot.error}'),
                );
              }

              final messages = snapshot.data!.docs;

              // Scroll to bottom when new messages arrive
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _scrollToBottom(userId);
              });

              return ListView.builder(
                controller: _scrollControllers[userId],
                padding: const EdgeInsets.all(16),
                itemCount: messages.length,
                itemBuilder: (context, index) {
                  final doc = messages[index];
                  final data = doc.data() as Map<String, dynamic>;
                  final message = data['message'] as String? ?? 'No message';
                  final isUser = data['isUser'] as bool? ?? true;
                  final senderName = data['senderName'] as String? ?? 'Unknown';
                  final timestamp = data['timestamp'] != null
                      ? (data['timestamp'] as Timestamp).toDate()
                      : DateTime.now();

                  // Safe handling of isRead field
                  final isRead = data.containsKey('isRead')
                      ? (data['isRead'] as bool? ?? true)
                      : true;

                  return Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: isUser ? MainAxisAlignment.start : MainAxisAlignment.end,
                      children: [
                        if (isUser)
                          const CircleAvatar(
                            radius: 16,
                            backgroundColor: Colors.amber,
                            child: Icon(Icons.person, size: 16, color: Colors.white),
                          ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isUser ? Colors.grey.shade100 : Colors.indigo.shade600,
                              borderRadius: BorderRadius.only(
                                topLeft: const Radius.circular(12),
                                topRight: const Radius.circular(12),
                                bottomLeft: isUser ? const Radius.circular(4) : const Radius.circular(12),
                                bottomRight: isUser ? const Radius.circular(12) : const Radius.circular(4),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  senderName,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: isUser ? Colors.grey.shade700 : Colors.white70,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  message,
                                  style: TextStyle(
                                    color: isUser ? Colors.black87 : Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _formatTime(timestamp),
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: isUser ? Colors.grey.shade500 : Colors.white60,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (!isUser)
                          Stack(
                            children: [
                              const CircleAvatar(
                                radius: 16,
                                backgroundColor: Colors.indigo,
                                child: Icon(Icons.admin_panel_settings, size: 16, color: Colors.white),
                              ),
                              if (!isRead)
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  child: Container(
                                    width: 12,
                                    height: 12,
                                    decoration: const BoxDecoration(
                                      color: Colors.green,
                                      shape: BoxShape.circle,
                                      border: Border.fromBorderSide(BorderSide(color: Colors.white, width: 2)),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),

        // Reply input
        Container(
          padding: const EdgeInsets.all(8),
          color: Colors.white,
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _replyControllers[userId]!,
                  decoration: const InputDecoration(
                    hintText: 'Type your reply...',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                  onSubmitted: (value) => _sendReply(userId, value),
                ),
              ),
              const SizedBox(width: 8),
              CircleAvatar(
                backgroundColor: Colors.indigo.shade600,
                child: IconButton(
                  icon: const Icon(Icons.send, color: Colors.white),
                  onPressed: () => _sendReply(userId, _replyControllers[userId]!.text),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _formatDateTime(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final messageDate = DateTime(date.year, date.month, date.day);

    if (messageDate == today) {
      return 'Today at ${_formatTime(date)}';
    } else if (messageDate == yesterday) {
      return 'Yesterday at ${_formatTime(date)}';
    } else {
      return '${date.day}/${date.month}/${date.year} ${_formatTime(date)}';
    }
  }

  String _formatTime(DateTime date) {
    return '${date.hour}:${date.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin Chat Dashboard'),
        backgroundColor: Colors.indigo.shade600,
      ),
      body: _selectedUserId == null
          ? _buildUserList()
          : SizedBox(
        height: screenHeight * 0.9,
        child: _buildChatView(_selectedUserId!),
      ),
    );
  }
}

// --- UPDATED GAMES WITH MULTIPLAYER MATCHMAKING ---

// Snake Game
class SnakeGame extends StatefulWidget {
  const SnakeGame({super.key});

  @override
  State<SnakeGame> createState() => _SnakeGameState();
}

class _SnakeGameState extends State<SnakeGame> {
  final int gridSize = 20;
  List<Offset> snake = [const Offset(5, 5)];
  Offset food = const Offset(10, 10);
  String direction = 'right';
  int score = 0;
  bool gameOver = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startGame();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startGame() {
    snake = [const Offset(5, 5)];
    food = _generateFood();
    direction = 'right';
    score = 0;
    gameOver = false;

    _timer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      if (!gameOver) {
        _moveSnake();
      } else {
        timer.cancel();
      }
    });
  }

  Offset _generateFood() {
    final random = Random();
    return Offset(
      random.nextInt(gridSize).toDouble(),
      random.nextInt(gridSize).toDouble(),
    );
  }

  void _moveSnake() {
    if (gameOver) return;

    setState(() {
      final head = snake.first;
      Offset newHead;

      switch (direction) {
        case 'up':
          newHead = Offset(head.dx, head.dy - 1);
          break;
        case 'down':
          newHead = Offset(head.dx, head.dy + 1);
          break;
        case 'left':
          newHead = Offset(head.dx - 1, head.dy);
          break;
        case 'right':
          newHead = Offset(head.dx + 1, head.dy);
          break;
        default:
          newHead = head;
      }

      // Check wall collision
      if (newHead.dx < 0 || newHead.dx >= gridSize || newHead.dy < 0 || newHead.dy >= gridSize) {
        gameOver = true;
        _handleGameOver();
        return;
      }

      // Check self collision
      if (snake.contains(newHead)) {
        gameOver = true;
        _handleGameOver();
        return;
      }

      snake.insert(0, newHead);

      // Check food collision
      if (newHead == food) {
        score += 10;
        food = _generateFood();
        // Don't remove tail when eating food (snake grows)
      } else {
        snake.removeLast();
      }
    });
  }

  void _changeDirection(String newDirection) {
    // Prevent 180-degree turns
    if ((direction == 'up' && newDirection == 'down') ||
        (direction == 'down' && newDirection == 'up') ||
        (direction == 'left' && newDirection == 'right') ||
        (direction == 'right' && newDirection == 'left')) {
      return;
    }
    direction = newDirection;
  }

  void _handleGameOver() {
    if (score >= 50) {
      _awardCoins();
    } else {
      _showGameOverDialog(
        'Game Over!\nScore: $score\nScore 50+ points to earn 100 coins!',
        showContinue: true,
      );
    }
  }

  Future<void> _awardCoins() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        final userDoc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
        final currentCoins = userDoc['coins'] ?? 0;
        final currentMaxCoinsEver = userDoc['maxCoinsEver'] ?? currentCoins;
        final coinsEarned = 100; // Fixed 100 coins for score >= 50

        await saveUserData(currentCoins + coinsEarned, (currentMaxCoinsEver + coinsEarned) ~/ 100,
            maxCoinsEver: currentMaxCoinsEver + coinsEarned);
        await saveTransaction('Snake Game', coinsEarned, DateTime.now(), 'earned');

        if (mounted) {
          _showGameOverDialog('Game Over!\nScore: $score\nYou earned $coinsEarned coins!', showContinue: false);
        }
      } catch (e) {
        print('Error awarding coins: $e');
        if (mounted) {
          _showGameOverDialog('Game Over!\nScore: $score\nError awarding coins.', showContinue: false);
        }
      }
    }
  }

  void _showGameOverDialog(String message, {bool showContinue = true}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Game Over'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _exitGame();
            },
            child: const Text('Exit'),
          ),
          if (showContinue)
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                _watchAdForContinue();
              },
              child: const Text('Watch Ad to Continue'),
            ),
        ],
      ),
    );
  }

  void _watchAdForContinue() {
    setState(() {
      gameOver = false;
      // Remove the last segment to make snake shorter when continuing
      if (snake.length > 3) {
        snake = snake.sublist(0, snake.length - 2);
      }
    });

    // Restart the timer
    _timer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      if (!gameOver) {
        _moveSnake();
      } else {
        timer.cancel();
      }
    });

    // Simulate ad watching
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Ad watched! Continue playing with a shorter snake.')),
    );
  }

  Future<void> _exitGame() async {
    _timer?.cancel();
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const GamesSelectionPage()),
          (route) => false,
    );
  }

  Future<void> _showExitConfirmation() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Exit Game?'),
        content: const Text('Are you sure you want to exit? Your progress will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Exit'),
          ),
        ],
      ),
    );

    if (result == true) {
      _exitGame();
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        title: const Text('Snake Game'),
        backgroundColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.exit_to_app),
          onPressed: _showExitConfirmation,
        ),
      ),
      body: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: screenHeight,
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(screenWidth * 0.04),
              child: Column(
                children: [
                  SizedBox(height: screenHeight * 0.02),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Text('Score: $score', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                      if (score >= 50)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.green.shade100,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.green),
                          ),
                          child: const Text(
                            '100 Coins!',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.green),
                          ),
                        ),
                    ],
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  Expanded(
                    child: Center(
                      child: Container(
                        width: min(screenWidth * 0.9, 400),
                        height: min(screenWidth * 0.9, 400),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.indigo.shade800, width: 2),
                          color: Colors.black,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Stack(
                          children: [
                            // Draw snake with face
                            for (int i = 0; i < snake.length; i++)
                              Positioned(
                                left: snake[i].dx * (min(screenWidth * 0.9, 400) / gridSize),
                                top: snake[i].dy * (min(screenWidth * 0.9, 400) / gridSize),
                                child: Container(
                                  width: min(screenWidth * 0.9, 400) / gridSize,
                                  height: min(screenWidth * 0.9, 400) / gridSize,
                                  decoration: BoxDecoration(
                                    color: i == 0 ? Colors.green : Colors.lightGreen,
                                    borderRadius: i == 0 ? BorderRadius.circular(10) : BorderRadius.circular(5),
                                    border: i == 0 ? Border.all(color: Colors.white, width: 1) : null,
                                  ),
                                  child: i == 0 ? const Icon(Icons.face, size: 12, color: Colors.white) : null,
                                ),
                              ),
                            // Draw food
                            Positioned(
                              left: food.dx * (min(screenWidth * 0.9, 400) / gridSize),
                              top: food.dy * (min(screenWidth * 0.9, 400) / gridSize),
                              child: Container(
                                width: min(screenWidth * 0.9, 400) / gridSize,
                                height: min(screenWidth * 0.9, 400) / gridSize,
                                decoration: BoxDecoration(
                                  color: Colors.red,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.fastfood, size: 12, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  if (!gameOver) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _buildControlButton(Icons.arrow_upward, 'up'),
                      ],
                    ),
                    SizedBox(height: screenHeight * 0.02),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _buildControlButton(Icons.arrow_back, 'left'),
                        SizedBox(width: screenWidth * 0.15),
                        _buildControlButton(Icons.arrow_forward, 'right'),
                      ],
                    ),
                    SizedBox(height: screenHeight * 0.02),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _buildControlButton(Icons.arrow_downward, 'down'),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildControlButton(IconData icon, String dir) {
    return IconButton(
      icon: Icon(icon, size: 40),
      onPressed: () => _changeDirection(dir),
      style: IconButton.styleFrom(
        backgroundColor: Colors.indigo.shade100,
        padding: const EdgeInsets.all(16),
      ),
    );
  }
}

class NumberPuzzleGame extends StatefulWidget {
  const NumberPuzzleGame({super.key});

  @override
  State<NumberPuzzleGame> createState() => _NumberPuzzleGameState();
}

class _NumberPuzzleGameState extends State<NumberPuzzleGame> {
  List<List<int>> board = [];
  int moves = 0;
  int movesLeft = 180;
  bool gameWon = false;
  Timer? _timer; // ADD THIS LINE

  @override
  void initState() {
    super.initState();
    _initializeGame();
  }
  Future<void> _showExitConfirmation() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Exit Game?'),
        content: const Text('Are you sure you want to exit? Your progress will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Exit'),
          ),
        ],
      ),
    );

    if (result == true) {
      _exitGame();
    }
  }

  Future<void> _exitGame() async {
    // Cancel any timers first
    _timer?.cancel();

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const GamesSelectionPage()),
          (route) => false,
    );
  }

  void _initializeGame() {
    // Create solved board
    board = [
      [1, 2, 3, 4],
      [5, 6, 7, 8],
      [9, 10, 11, 12],
      [13, 14, 15, 0]
    ];
  }

  Offset _findEmptyPosition() {
    for (int i = 0; i < 4; i++) {
      for (int j = 0; j < 4; j++) {
        if (board[i][j] == 0) {
          return Offset(i.toDouble(), j.toDouble());
        }
      }
    }
    return const Offset(-1, -1);
  }

  List<Offset> _getValidMoves(Offset position) {
    final List<Offset> moves = [];
    final directions = [
      const Offset(-1, 0), // up
      const Offset(1, 0),  // down
      const Offset(0, -1), // left
      const Offset(0, 1),  // right
    ];

    for (final dir in directions) {
      final newPos = Offset(position.dx + dir.dx, position.dy + dir.dy);
      if (newPos.dx >= 0 && newPos.dx < 4 && newPos.dy >= 0 && newPos.dy < 4) {
        moves.add(newPos);
      }
    }
    return moves;
  }

  void _swapTiles(Offset pos1, Offset pos2) {
    final temp = board[pos1.dx.toInt()][pos1.dy.toInt()];
    board[pos1.dx.toInt()][pos1.dy.toInt()] = board[pos2.dx.toInt()][pos2.dy.toInt()];
    board[pos2.dx.toInt()][pos2.dy.toInt()] = temp;
  }

  void _moveTile(int row, int col) {
    if (gameWon) return;

    final emptyPos = _findEmptyPosition();
    final clickedPos = Offset(row.toDouble(), col.toDouble());
    final validMoves = _getValidMoves(emptyPos);

    if (validMoves.contains(clickedPos)) {
      setState(() {
        _swapTiles(emptyPos, clickedPos);
        moves++;
        movesLeft--;
        _checkWin();

        if (movesLeft <= 0 && !gameWon) {
          _showMovesExhaustedDialog();
        }
      });
    }
  }

  void _checkWin() {
    final solved = [
      [1, 2, 3, 4],
      [5, 6, 7, 8],
      [9, 10, 11, 12],
      [13, 14, 15, 0]
    ];

    bool isSolved = true;
    for (int i = 0; i < 4; i++) {
      for (int j = 0; j < 4; j++) {
        if (board[i][j] != solved[i][j]) {
          isSolved = false;
          break;
        }
      }
      if (!isSolved) break;
    }

    if (isSolved) {
      gameWon = true;
      _awardCoins();
    }
  }

  Future<void> _awardCoins() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        final userDoc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
        final currentCoins = userDoc['coins'] ?? 0;
        final currentMaxCoinsEver = userDoc['maxCoinsEver'] ?? currentCoins;
        final coinsEarned = 100;

        await saveUserData(currentCoins + coinsEarned, (currentMaxCoinsEver + coinsEarned) ~/ 100,
            maxCoinsEver: currentMaxCoinsEver + coinsEarned);
        await saveTransaction('Number Puzzle', coinsEarned, DateTime.now(), 'earned');

        if (mounted) {
          _showGameOverDialog('Congratulations!\nYou solved the puzzle in $moves moves!\nEarned $coinsEarned coins!');
        }
      } catch (e) {
        print('Error awarding coins: $e');
      }
    }
  }

  void _showMovesExhaustedDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Moves Exhausted!'),
        content: const Text('You have run out of moves. Watch an ad to get 50 more moves or exit the game.'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _exitGame();
            },
            child: const Text('Exit'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _watchAdForMoves();
            },
            child: const Text('Watch Ad'),
          ),
        ],
      ),
    );
  }

  void _watchAdForMoves() {
    setState(() {
      movesLeft = 50;
    });
    // Simulate ad watching
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('+50 moves added! Continue playing.')),
    );
  }

  void _showGameOverDialog(String message) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Game Over'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _exitGame();
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        title: const Text('Number Puzzle'),
        backgroundColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.exit_to_app),
          onPressed: _showExitConfirmation,
        ),
      ),
      body: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: screenHeight,
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(screenWidth * 0.04),
              child: Column(
                children: [
                  SizedBox(height: screenHeight * 0.02),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Text('Moves: $moves', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                      Text('Moves Left: $movesLeft', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  Expanded(
                    child: Center(
                      child: Container(
                        width: min(screenWidth * 0.8, 300),
                        height: min(screenWidth * 0.8, 300),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.indigo.shade800, width: 2),
                          borderRadius: BorderRadius.circular(10),
                          color: Colors.indigo.shade100,
                        ),
                        child: GridView.builder(
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                          ),
                          itemCount: 16,
                          itemBuilder: (context, index) {
                            final row = index ~/ 4;
                            final col = index % 4;
                            final number = board[row][col];

                            return number == 0
                                ? Container() // Empty tile
                                : GestureDetector(
                              onTap: () => _moveTile(row, col),
                              child: Container(
                                margin: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  color: Colors.indigo.shade600,
                                  borderRadius: BorderRadius.circular(8),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.indigo.shade800,
                                      blurRadius: 4,
                                      offset: const Offset(2, 2),
                                    ),
                                  ],
                                ),
                                child: Center(
                                  child: Text(
                                    number.toString(),
                                    style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Memory Match Game
class MemoryMatchGame extends StatefulWidget {
  const MemoryMatchGame({super.key});

  @override
  State<MemoryMatchGame> createState() => _MemoryMatchGameState();
}

class _MemoryMatchGameState extends State<MemoryMatchGame> {
  List<String> cardValues = ['🍎', '🍌', '🍒', '🍇', '🍊', '🍋', '🥝', '🍑'];
  List<String> gameCards = [];
  List<bool> cardFlipped = [];
  List<bool> cardMatched = [];
  int? firstSelectedIndex;
  int? secondSelectedIndex;
  int moves = 0;
  int movesLeft = 16;
  int matches = 0;
  bool gameWon = false;
  Timer? _timer; // ADD THIS LINE

  @override
  void initState() {
    super.initState();
    _initializeGame();
  }

  void _initializeGame() {
    gameCards = [...cardValues, ...cardValues]..shuffle();
    cardFlipped = List.generate(gameCards.length, (_) => false);
    cardMatched = List.generate(gameCards.length, (_) => false);
    firstSelectedIndex = null;
    secondSelectedIndex = null;
    moves = 0;
    movesLeft = 16;
    matches = 0;
    gameWon = false;
  }
  Future<void> _showExitConfirmation() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Exit Game?'),
        content: const Text('Are you sure you want to exit? Your progress will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Exit'),
          ),
        ],
      ),
    );

    if (result == true) {
      _exitGame();
    }
  }

  Future<void> _exitGame() async {
    // Cancel any timers first
    _timer?.cancel();

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const GamesSelectionPage()),
          (route) => false,
    );
  }

  void _flipCard(int index) {
    if (cardFlipped[index] || cardMatched[index] || secondSelectedIndex != null || movesLeft <= 0) return;

    setState(() {
      cardFlipped[index] = true;

      if (firstSelectedIndex == null) {
        firstSelectedIndex = index;
      } else {
        secondSelectedIndex = index;
        moves++;
        movesLeft--;

        // Check for match
        if (gameCards[firstSelectedIndex!] == gameCards[secondSelectedIndex!]) {
          cardMatched[firstSelectedIndex!] = true;
          cardMatched[secondSelectedIndex!] = true;
          matches++;
          firstSelectedIndex = null;
          secondSelectedIndex = null;

          if (matches == cardValues.length) {
            gameWon = true;
            _awardCoins();
          }
        } else {
          Future.delayed(const Duration(milliseconds: 1000), () {
            setState(() {
              cardFlipped[firstSelectedIndex!] = false;
              cardFlipped[secondSelectedIndex!] = false;
              firstSelectedIndex = null;
              secondSelectedIndex = null;
            });
          });
        }
      }

      if (movesLeft <= 0 && !gameWon) {
        _showMovesExhaustedDialog();
      }
    });
  }

  Future<void> _awardCoins() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        final userDoc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
        final currentCoins = userDoc['coins'] ?? 0;
        final currentMaxCoinsEver = userDoc['maxCoinsEver'] ?? currentCoins;
        final coinsEarned = 100;

        await saveUserData(currentCoins + coinsEarned, (currentMaxCoinsEver + coinsEarned) ~/ 100,
            maxCoinsEver: currentMaxCoinsEver + coinsEarned);
        await saveTransaction('Memory Match Win', coinsEarned, DateTime.now(), 'earned');

        if (mounted) {
          _showGameOverDialog('Congratulations!\nYou won Memory Match in $moves moves!\nEarned $coinsEarned coins!');
        }
      } catch (e) {
        print('Error awarding coins: $e');
      }
    }
  }

  void _showMovesExhaustedDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Moves Exhausted!'),
        content: const Text('You have run out of moves. Watch an ad to get 5 more moves or exit the game.'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _exitGame();
            },
            child: const Text('Exit'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _watchAdForMoves();
            },
            child: const Text('Watch Ad'),
          ),
        ],
      ),
    );
  }

  void _watchAdForMoves() {
    setState(() {
      movesLeft = 5;
    });
    // Simulate ad watching
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('+5 moves added! Continue playing.')),
    );
  }

  void _showGameOverDialog(String message) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Game Over'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _exitGame();
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Widget _buildCard(int index) {
    return GestureDetector(
      onTap: () => _flipCard(index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: cardFlipped[index] || cardMatched[index]
              ? Colors.white
              : Colors.indigo.shade400,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.indigo.shade800, width: 2),
          boxShadow: [
            BoxShadow(
              color: Colors.indigo.shade800.withOpacity(0.3),
              blurRadius: 6,
              offset: const Offset(2, 2),
            ),
          ],
        ),
        child: Center(
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: cardFlipped[index] || cardMatched[index] ? 1.0 : 0.0,
            child: Text(
              gameCards[index],
              style: TextStyle(
                fontSize: 24,
                color: cardMatched[index] ? Colors.green : Colors.black,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        title: const Text('Memory Match'),
        backgroundColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.exit_to_app),
          onPressed: _showExitConfirmation,
        ),
      ),
      body: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: screenHeight,
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(screenWidth * 0.04),
              child: Column(
                children: [
                  SizedBox(height: screenHeight * 0.02),
                  Card(
                    color: Colors.indigo.shade100,
                    child: Padding(
                      padding: EdgeInsets.all(screenWidth * 0.03),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          Text('Moves: $moves', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          Text('Matches: $matches/8', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          Text('Moves Left: $movesLeft', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  Expanded(
                    child: GridView.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 4,
                        crossAxisSpacing: screenWidth * 0.02,
                        mainAxisSpacing: screenWidth * 0.02,
                        childAspectRatio: 1.0,
                      ),
                      itemCount: gameCards.length,
                      itemBuilder: (context, index) => _buildCard(index),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Connect Four Game with multiplayer
class ConnectFourGame extends StatefulWidget {
  const ConnectFourGame({super.key});

  @override
  State<ConnectFourGame> createState() => _ConnectFourGameState();
}

class _ConnectFourGameState extends State<ConnectFourGame> {
  List<List<String>> board = List.generate(6, (_) => List.filled(7, ''));
  bool isRedTurn = true;
  String winner = '';
  Timer? _timer;
  int remainingTime = 60;
  bool gameStarted = false;

  @override
  void initState() {
    super.initState();
    _startGame();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startGame() {
    board = List.generate(6, (_) => List.filled(7, ''));
    isRedTurn = true;
    winner = '';
    gameStarted = true;
    remainingTime = 60;

    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (remainingTime > 0 && gameStarted && winner.isEmpty) {
        setState(() {
          remainingTime--;
        });
      } else if (remainingTime <= 0 && gameStarted && winner.isEmpty) {
        timer.cancel();
        setState(() {
          winner = 'Draw - Time\'s up!';
          _awardCoins();
        });
      }
    });
  }

  void _switchPlayer() {
    setState(() {
      isRedTurn = !isRedTurn;
      remainingTime = 60;
    });
  }

  void _dropPiece(int column) {
    if (winner != '' || !gameStarted) return;

    for (int row = 5; row >= 0; row--) {
      if (board[row][column] == '') {
        setState(() {
          board[row][column] = isRedTurn ? '🔴' : '🟡';
          isRedTurn = !isRedTurn;
          remainingTime = 60;
        });
        _checkWinner(row, column);
        break;
      }
    }
  }

  void _checkWinner(int row, int column) {
    final piece = board[row][column];

    // Check horizontal
    for (int c = 0; c <= 3; c++) {
      if (board[row][c] == piece &&
          board[row][c + 1] == piece &&
          board[row][c + 2] == piece &&
          board[row][c + 3] == piece) {
        _setWinner(piece);
        return;
      }
    }

    // Check vertical
    for (int r = 0; r <= 2; r++) {
      if (board[r][column] == piece &&
          board[r + 1][column] == piece &&
          board[r + 2][column] == piece &&
          board[r + 3][column] == piece) {
        _setWinner(piece);
        return;
      }
    }

    // Check diagonal (top-left to bottom-right)
    for (int r = 0; r <= 2; r++) {
      for (int c = 0; c <= 3; c++) {
        if (board[r][c] == piece &&
            board[r + 1][c + 1] == piece &&
            board[r + 2][c + 2] == piece &&
            board[r + 3][c + 3] == piece) {
          _setWinner(piece);
          return;
        }
      }
    }

    // Check diagonal (top-right to bottom-left)
    for (int r = 0; r <= 2; r++) {
      for (int c = 3; c < 7; c++) {
        if (board[r][c] == piece &&
            board[r + 1][c - 1] == piece &&
            board[r + 2][c - 2] == piece &&
            board[r + 3][c - 3] == piece) {
          _setWinner(piece);
          return;
        }
      }
    }
  }

  void _setWinner(String piece) {
    setState(() {
      winner = piece;
      gameStarted = false;
    });
    _timer?.cancel();
    _awardCoins();
  }

  Future<void> _awardCoins() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        final userDoc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
        final currentCoins = userDoc['coins'] ?? 0;
        final currentMaxCoinsEver = userDoc['maxCoinsEver'] ?? currentCoins;
        final coinsEarned = 100;

        await saveUserData(currentCoins + coinsEarned, (currentMaxCoinsEver + coinsEarned) ~/ 100,
            maxCoinsEver: currentMaxCoinsEver + coinsEarned);
        await saveTransaction('Connect Four Win', coinsEarned, DateTime.now(), 'earned');

        if (mounted) {
          _showGameOverDialog('$winner wins!\nEarned $coinsEarned coins!');
        }
      } catch (e) {
        print('Error awarding coins: $e');
      }
    }
  }

  void _showGameOverDialog(String message) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Game Over'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _exitGame();
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _exitGame() async {
    _timer?.cancel();
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const GamesSelectionPage()),
          (route) => false,
    );
  }

  Future<void> _showExitConfirmation() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Exit Game?'),
        content: const Text('Are you sure you want to exit? Your progress will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Exit'),
          ),
        ],
      ),
    );

    if (result == true) {
      _exitGame();
    }
  }

  Widget _buildCell(int row, int col) {
    return GestureDetector(
      onTap: () => _dropPiece(col),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.blue.shade300,
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: Colors.blue.shade800.withOpacity(0.3),
              blurRadius: 6,
              offset: const Offset(2, 2),
            ),
          ],
        ),
        child: Center(
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 300),
            opacity: board[row][col].isEmpty ? 0.0 : 1.0,
            child: Text(
              board[row][col],
              style: const TextStyle(fontSize: 24),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        title: const Text('Connect Four'),
        backgroundColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.exit_to_app),
          onPressed: _showExitConfirmation,
        ),
      ),
      body: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: screenHeight,
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(screenWidth * 0.04),
              child: Column(
                children: [
                  SizedBox(height: screenHeight * 0.02),
                  Card(
                    color: Colors.indigo.shade100,
                    child: Padding(
                      padding: EdgeInsets.all(screenWidth * 0.03),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          Text('Time: ${remainingTime}s', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          Text(
                            'Current: ${isRedTurn ? '🔴 Red' : '🟡 Yellow'}',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.indigo.shade800),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  Container(
                    height: min(screenHeight * 0.5, screenWidth * 0.8),
                    width: screenWidth * 0.9,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.blue.shade800, width: 3),
                      borderRadius: BorderRadius.circular(12),
                      color: Colors.blue.shade100,
                    ),
                    child: GridView.builder(
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 7,
                        childAspectRatio: 1.0,
                      ),
                      itemCount: 42,
                      itemBuilder: (context, index) {
                        int row = index ~/ 7;
                        int col = index % 7;
                        return _buildCell(row, col);
                      },
                    ),
                  ),
                  if (winner != '')
                    Text(
                      winner,
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- UPDATED REWARD PAGE ---

class RewardPage extends StatefulWidget {
  const RewardPage({super.key});

  @override
  State<RewardPage> createState() => _RewardPageState();
}

class _RewardPageState extends State<RewardPage> {
  String avatar = 'assets/default_avatar.png';
  int _selectedIndex = 1;
  StreamSubscription<DocumentSnapshot>? _userSub;

  // Local state variables
  int _localCoins = 0;
  int _localLevel = 0;
  int _localMaxCoinsEver = 0;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _userSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((snap) {
        if (mounted && snap.exists) {
          final data = snap.data()!;
          setState(() {
            _localCoins = data['coins'] ?? 0;
            _localMaxCoinsEver = data['maxCoinsEver'] ?? _localCoins;
            _localLevel = (_localMaxCoinsEver / 100).floor();
            avatar = data['avatar'] ?? 'assets/default_avatar.png';
          });
        }
      }, onError: (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error fetching user data: $e')),
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _userSub?.cancel();
    super.dispose();
  }

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
    if (_selectedIndex == 0) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const MyHomePage()));
    } else if (_selectedIndex == 2) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const LeaderboardPage()));
    }
  }

  Future<void> _redeemGift(Map<String, dynamic> card) async {
    final v = card['amount'] as int;
    final cost = v * 1000;
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Redeem ${card['name']}'),
        content: Text('This will cost $cost coins. Confirm?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Redeem'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      if (_localCoins >= cost) {
        final now = DateTime.now();
        final oldCoins = _localCoins;
        final user = FirebaseAuth.instance.currentUser;

        try {
          // Deduct coins
          await saveUserData(_localCoins - cost, _localLevel, maxCoinsEver: _localMaxCoinsEver);
          await saveTransaction(card['name'], cost, now, 'spent');

          // Create reward request
          final userDoc = await FirebaseFirestore.instance.collection('users').doc(user?.uid).get();
          final userData = userDoc.data()!;

          await FirebaseFirestore.instance.collection('reward_requests').add({
            'userId': user?.uid,
            'userName': userData['displayName'] ?? 'Anonymous',
            'userEmail': userData['email'] ?? 'No Email',
            'rewardName': card['name'],
            'coinsSpent': cost,
            'amount': v,
            'status': 'pending',
            'requestedAt': Timestamp.now(),
            'userAvatar': userData['avatar'] ?? 'assets/default_avatar.png',
          });

          if (!mounted) return;
          await showDialog(
            context: context,
            builder: (dialogContext) => AlertDialog(
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Lottie.asset(
                    'assets/animations/success.json',
                    height: 100,
                    repeat: false,
                    errorBuilder: (context, error, stackTrace) {
                      return const Icon(Icons.check_circle, size: 100, color: Colors.green);
                    },
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Reward Request Submitted Successfully!\n\nOur team will process your request within 7 days.\n\nYou will receive your reward via email. Please check your spam folder if you don\'t see it in your inbox.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        } catch (e) {
          if (mounted) {
            _localCoins = oldCoins;
          }
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to redeem: ${e.toString()}')),
          );
        }
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Not enough coins!')),
        );
      }
    }
  }

  Widget _drawerItem(IconData icon, String text, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: ListTile(
        leading: Icon(icon, color: Colors.white),
        title: Text(text,
            style: const TextStyle(color: Colors.white, fontSize: 20)),
        onTap: onTap,
      ),
    );
  }

  Widget _buildGiftCardItem(Map<String, dynamic> card) {
    final cost = card['amount'] * 1000;
    return Card(
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [Colors.indigo.shade100, Colors.indigo.shade200],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.indigo.shade600,
                  shape: BoxShape.circle,
                ),
                child: Icon(card['icon'], color: Colors.white, size: 30),
              ),
              const SizedBox(height: 10),
              Text(
                card['name'],
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.indigo,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.indigo.shade600,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$cost coins',
                  style: const TextStyle(
                    fontSize: 14,
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => _redeemGift(card),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                  ),
                  child: const Text('Redeem', style: TextStyle(color: Colors.white)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  final List<Map<String, dynamic>> _giftCards = [
    {
      'name': 'Play Store ₹10',
      'icon': Icons.shop,
      'color': Colors.green,
      'amount': 10,
    },
    {
      'name': 'Play Store ₹20',
      'icon': Icons.shop,
      'color': Colors.green,
      'amount': 20,
    },
    {
      'name': 'Play Store ₹50',
      'icon': Icons.shop,
      'color': Colors.green,
      'amount': 50,
    },
    {
      'name': 'Amazon ₹10',
      'icon': Icons.card_giftcard,
      'color': Colors.orange,
      'amount': 10,
    },
    {
      'name': 'Amazon ₹20',
      'icon': Icons.card_giftcard,
      'color': Colors.orange,
      'amount': 20,
    },
    {
      'name': 'Amazon ₹50',
      'icon': Icons.card_giftcard,
      'color': Colors.orange,
      'amount': 50,
    },
  ];

  Widget _buildTransactionItem(Map<String, dynamic> transaction) {
    final isEarned = transaction['type'] == 'earned';
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: isEarned ? Colors.green.shade100 : Colors.red.shade100,
          child: Icon(isEarned ? Icons.add_circle : Icons.outbound, color: isEarned ? Colors.green : Colors.red),
        ),
        title: Text(
          transaction['item'],
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text('Coins: ${transaction['coins']} | Date: ${transaction['date']}'),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: isEarned ? Colors.green.shade100 : Colors.red.shade100,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            isEarned ? 'Earned' : 'Redeemed',
            style: TextStyle(color: isEarned ? Colors.green : Colors.red, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? 'no-uid';
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        elevation: 10,
        shadowColor: Colors.indigo.shade600,
        leading: Builder(builder: (context) {
          return IconButton(
            icon: const Icon(Icons.menu, size: 30),
            onPressed: () => Scaffold.of(context).openDrawer(),
          );
        }),
        title: Center(child: Image.asset('assets/title.png', height: screenHeight * 0.1)),
        actions: [
          IconButton(
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (context) => const ProfilePage()));
            },
            icon: CircleAvatar(
              backgroundImage: AssetImage(avatar),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Header with coins and level
            Container(
              padding: EdgeInsets.all(screenWidth * 0.05),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.indigo.shade600, Colors.purple.shade600],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: const BorderRadius.only(
                  bottomLeft: Radius.circular(30),
                  bottomRight: Radius.circular(30),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Your Balance',
                        style: TextStyle(fontSize: 16, color: Colors.white70),
                      ),
                      Text(
                        '$_localCoins Coins',
                        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      Text(
                        'Level $_localLevel',
                        style: const TextStyle(fontSize: 14, color: Colors.white70),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.2),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.monetization_on, size: 40, color: Colors.white),
                  ),
                ],
              ),
            ),

            Padding(
              padding: EdgeInsets.fromLTRB(screenWidth * 0.04, screenHeight * 0.025, screenWidth * 0.04, screenHeight * 0.0125),
              child: const Text(
                'Available Rewards',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.indigo),
              ),
            ),

            // Gift Cards Grid
            Padding(
              padding: EdgeInsets.all(screenWidth * 0.04),
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: screenWidth * 0.04,
                  mainAxisSpacing: screenWidth * 0.04,
                  childAspectRatio: 0.8,
                ),
                itemCount: _giftCards.length,
                itemBuilder: (context, index) {
                  final card = _giftCards[index];
                  return _buildGiftCardItem(card);
                },
              ),
            ),

            Padding(
              padding: EdgeInsets.all(screenWidth * 0.04),
              child: const Text(
                'Note: Rewards will be delivered to your email within 7 days after successful redemption. Please check your spam folder if you don\'t see the email in your inbox.',
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.indigo,
                  fontStyle: FontStyle.italic,
                ),
                textAlign: TextAlign.center,
              ),
            ),

            Padding(
              padding: EdgeInsets.fromLTRB(screenWidth * 0.04, screenHeight * 0.025, screenWidth * 0.04, screenHeight * 0.0125),
              child: const Text(
                'Transaction History',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.indigo),
              ),
            ),

            StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .doc(uid)
                  .collection('transactions')
                  .orderBy('date', descending: true)
                  .limit(10)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(child: Text('Error: ${snapshot.error}'));
                }
                if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: Text('No transactions yet', style: TextStyle(color: Colors.grey))),
                  );
                }
                final transactions = snapshot.data!.docs.map((d) => {
                  'item': d['item'],
                  'coins': d['coins'],
                  'date': (d['date'] as Timestamp).toDate().toString().substring(0, 10),
                  'type': d['type'],
                }).toList();

                return Padding(
                  padding: EdgeInsets.fromLTRB(screenWidth * 0.04, screenHeight * 0.01, screenWidth * 0.04, screenHeight * 0.025),
                  child: ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: transactions.length,
                    itemBuilder: (context, index) {
                      final transaction = transactions[index];
                      return _buildTransactionItem(transaction);
                    },
                  ),
                );
              },
            ),
          ],
        ),
      ),
      bottomNavigationBar: BottomNavigationBar(
        items: const <BottomNavigationBarItem>[
          BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
          BottomNavigationBarItem(icon: Icon(Icons.payment), label: 'Rewards'),
          BottomNavigationBarItem(icon: Icon(Icons.leaderboard), label: 'Leaderboard'),
        ],
        currentIndex: _selectedIndex,
        onTap: _onItemTapped,
        selectedItemColor: Colors.indigo.shade600,
        backgroundColor: Colors.indigo.shade300,
        elevation: 20,
      ),
      drawer: Drawer(
        backgroundColor: Colors.black54,
        elevation: 20,
        shadowColor: Colors.indigo,
        child: Column(
          children: [
            Center(child: Image.asset('assets/title.png', height: screenHeight * 0.12)),
            Expanded(
              child: ListView(
                children: [
                  _drawerItem(Icons.message_outlined, 'Chat with us', () {Navigator.push(context, MaterialPageRoute(builder: (context) => const ChatSupportPage()));}),
                  _drawerItem(Icons.play_arrow, 'Watch Ad & Earn', () {
                    Navigator.pop(context); // Close drawer
                    _watchAdAndEarn();
                  }),
                  _drawerItem(Icons.info, 'About Us', () {Navigator.push(context, MaterialPageRoute(builder: (context) => const AboutUsPage()));}),
                  _drawerItem(Icons.logout, 'Logout', () async {
                    await FirebaseAuth.instance.signOut();
                    if (context.mounted) {
                      Navigator.pushAndRemoveUntil(
                        context,
                        MaterialPageRoute(builder: (_) => const AuthGate()),
                            (route) => false,
                      );
                    }
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _watchAdAndEarn() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      final currentCoins = userDoc['coins'] ?? 0;
      final currentMaxCoinsEver = userDoc['maxCoinsEver'] ?? currentCoins;
      final coinsEarned = 10;

      await saveUserData(currentCoins + coinsEarned, _localLevel, maxCoinsEver: currentMaxCoinsEver + coinsEarned);
      await saveTransaction('Watch Ad', coinsEarned, DateTime.now(), 'earned');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('+10 coins earned from watching ad!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving coins: $e')),
        );
      }
    }
  }
}

// --- UPDATED LEADERBOARD PAGE ---

class LeaderboardPage extends StatefulWidget {
  const LeaderboardPage({super.key});

  @override
  State<LeaderboardPage> createState() => _LeaderboardPageState();
}

class _LeaderboardPageState extends State<LeaderboardPage> {
  List<Map<String, dynamic>> users = [];
  String avatar = 'assets/default_avatar.png';
  int _selectedIndex = 2;
  StreamSubscription<DocumentSnapshot>? _userSub;

  // Local state variables
  int _localCoins = 0;
  int _localLevel = 0;
  int _localMaxCoinsEver = 0;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _userSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((snap) {
        if (mounted && snap.exists) {
          final data = snap.data()!;
          setState(() {
            _localCoins = data['coins'] ?? 0;
            _localMaxCoinsEver = data['maxCoinsEver'] ?? _localCoins;
            _localLevel = (_localMaxCoinsEver / 100).floor();
            avatar = data['avatar'] ?? 'assets/default_avatar.png';
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _userSub?.cancel();
    super.dispose();
  }

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
    if (_selectedIndex == 0) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const MyHomePage()));
    } else if (_selectedIndex == 1) {
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const RewardPage()));
    }
  }

  Widget _drawerItem(IconData icon, String text, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: ListTile(
        leading: Icon(icon, color: Colors.white),
        title: Text(text,
            style: const TextStyle(color: Colors.white, fontSize: 20)),
        onTap: onTap,
      ),
    );
  }

  Widget _buildRankIcon(int rank) {
    switch (rank) {
      case 1:
        return const Icon(Icons.emoji_events, color: Colors.amber, size: 32);
      case 2:
        return Icon(Icons.emoji_events, color: Colors.grey, size: 32);
      case 3:
        return const Icon(Icons.emoji_events, color: Colors.brown, size: 32);
      default:
        return CircleAvatar(
          backgroundColor: Colors.indigo.shade100,
          child: Text('$rank', style: const TextStyle(color: Colors.indigo, fontWeight: FontWeight.bold)),
        );
    }
  }

  Color _getRankColor(int rank) {
    switch (rank) {
      case 1:
        return Colors.amber.shade100;
      case 2:
        return Colors.grey.shade100;
      case 3:
        return Colors.brown.shade100;
      default:
        return Colors.white;
    }
  }

  Color _getRankBorderColor(int rank) {
    switch (rank) {
      case 1:
        return Colors.amber.shade300;
      case 2:
        return Colors.grey.shade300;
      case 3:
        return Colors.brown.shade300;
      default:
        return Colors.grey.shade300;
    }
  }

  Widget _buildLeaderboardItem(int rank, Map<String, dynamic> user) {
    final userCoins = user['coins'] ?? 0;
    final userMaxCoinsEver = user['maxCoinsEver'] ?? userCoins;
    final userLevel = (userMaxCoinsEver / 100).floor();

    return Card(
      elevation: rank <= 3 ? 4 : 1,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: _getRankBorderColor(rank),
          width: rank <= 3 ? 2 : 1,
        ),
      ),
      color: _getRankColor(rank),
      child: ListTile(
        leading: _buildRankIcon(rank),
        title: Text(
          user['displayName'] ?? 'Anonymous',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: rank <= 3 ? Colors.indigo.shade900 : Colors.black87,
            fontSize: rank <= 3 ? 16 : 14,
          ),
        ),
        subtitle: Text(
          'Level: $userLevel | Coins: $userCoins',
          style: TextStyle(
            fontWeight: rank <= 3 ? FontWeight.w600 : FontWeight.normal,
            color: rank <= 3 ? Colors.indigo.shade700 : Colors.grey.shade700,
          ),
        ),
        trailing: rank <= 3 ? _buildMedalBadge(rank) : null,
      ),
    );
  }

  Widget _buildMedalBadge(int rank) {
    String medalText;
    Color medalColor;

    switch (rank) {
      case 1:
        medalText = 'GOLD';
        medalColor = Colors.amber;
        break;
      case 2:
        medalText = 'SILVER';
        medalColor = Colors.grey;
        break;
      case 3:
        medalText = 'BRONZE';
        medalColor = Colors.brown;
        break;
      default:
        medalText = '';
        medalColor = Colors.transparent;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: medalColor,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: medalColor,
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        medalText,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.bold,
          fontSize: 10,
        ),
      ),
    );
  }

  Widget _buildTopThreeHeader() {
    if (users.length < 3) return const SizedBox();

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.indigo.shade600, Colors.purple.shade600],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.indigo.shade300,
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          const Text(
            '🏆 TOP 3 PLAYERS 🏆',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildTopThreeItem(2, users[1]), // 2nd place
              _buildTopThreeItem(1, users[0]), // 1st place
              _buildTopThreeItem(3, users[2]), // 3rd place
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTopThreeItem(int rank, Map<String, dynamic> user) {
    final userCoins = user['coins'] ?? 0;
    final userMaxCoinsEver = user['maxCoinsEver'] ?? userCoins;
    final userLevel = (userMaxCoinsEver / 100).floor();

    double size;
    Color glowColor;

    switch (rank) {
      case 1:
        size = 100;
        glowColor = Colors.amber;
        break;
      case 2:
        size = 80;
        glowColor = Colors.grey.shade300;
        break;
      case 3:
        size = 80;
        glowColor = Colors.brown;
        break;
      default:
        size = 80;
        glowColor = Colors.transparent;
    }

    return Column(
      children: [
        Stack(
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: glowColor,
                    blurRadius: 15,
                    spreadRadius: 5,
                  ),
                ],
              ),
              child: CircleAvatar(
                radius: size / 2,
                backgroundColor: Colors.white,
                child: _buildRankIcon(rank),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: 80,
          child: Text(
            user['displayName'] ?? 'Anonymous',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Text(
          'Lvl: $userLevel',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 11,
          ),
        ),
        Text(
          '${user['coins'] ?? 0} coins',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    final user = FirebaseAuth.instance.currentUser;
    final uid = user?.uid ?? 'no-uid';
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        elevation: 10,
        shadowColor: Colors.indigo.shade600,
        leading: Builder(builder: (context) {
          return IconButton(
            icon: const Icon(Icons.menu, size: 30),
            onPressed: () => Scaffold.of(context).openDrawer(),
          );
        }),
        title: Center(child: Image.asset('assets/title.png', height: screenHeight * 0.1)),
        actions: [
          IconButton(
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (context) => const ProfilePage()));
            },
            icon: CircleAvatar(
              backgroundImage: AssetImage(avatar),
            ),
          ),
        ],
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .orderBy('maxCoinsEver', descending: true)
            .limit(10) // Only show top 10 players
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}'));
          }
          if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
            return const Center(child: Text('No users found'));
          }
          users = snapshot.data!.docs.map((d) {
            final data = d.data() as Map<String, dynamic>;
            final coins = data['coins'] ?? 0;
            final maxCoinsEver = data['maxCoinsEver'] ?? coins;
            return {
              ...data,
              'uid': d.id,
              'coins': coins,
              'maxCoinsEver': maxCoinsEver,
            };
          }).toList();

          int? myRank;
          Map<String, dynamic>? myData;
          for (int i = 0; i < users.length; i++) {
            if (users[i]['uid'] == uid) {
              myRank = i + 1;
              myData = users[i];
              break;
            }
          }

          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: EdgeInsets.fromLTRB(screenWidth * 0.04, screenHeight * 0.025, screenWidth * 0.04, screenHeight * 0.0125),
                  child: const Text(
                    'Leaderboard - Top 10',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                ),

                if (users.length >= 3) _buildTopThreeHeader(),

                if (myRank != null && myData != null)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: screenWidth * 0.04, vertical: screenHeight * 0.01),
                    child: Card(
                      color: Colors.indigo.shade100,
                      elevation: 3,
                      child: ListTile(
                        leading: _buildRankIcon(myRank),
                        title: const Text(
                          'Your Position',
                          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo),
                        ),
                        subtitle: Text(
                          '${myData['displayName'] ?? 'Anonymous'} | Level: ${((myData['maxCoinsEver'] ?? myData['coins']) / 100).floor()} | Coins: ${myData['coins']}',
                        ),
                      ),
                    ),
                  ),

                Padding(
                  padding: EdgeInsets.fromLTRB(screenWidth * 0.04, screenHeight * 0.02, screenWidth * 0.04, screenHeight * 0.01),
                  child: const Text(
                    'Top Players',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Colors.white),
                  ),
                ),

                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.symmetric(horizontal: screenWidth * 0.04),
                  itemCount: users.length,
                  itemBuilder: (context, index) {
                    final userData = users[index];
                    return _buildLeaderboardItem(index + 1, userData);
                  },
                ),
              ],
            ),
          );
        },
      ),
      bottomNavigationBar: BottomNavigationBar(
        items: const <BottomNavigationBarItem>[
          BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
          BottomNavigationBarItem(icon: Icon(Icons.payment), label: 'Rewards'),
          BottomNavigationBarItem(icon: Icon(Icons.leaderboard), label: 'Leaderboard'),
        ],
        currentIndex: _selectedIndex,
        onTap: _onItemTapped,
        selectedItemColor: Colors.indigo.shade600,
        backgroundColor: Colors.indigo.shade300,
        elevation: 20,
      ),
      drawer: Drawer(
        backgroundColor: Colors.black54,
        elevation: 20,
        shadowColor: Colors.indigo,
        child: Column(
          children: [
            Center(child: Image.asset('assets/title.png', height: screenHeight * 0.12)),
            Expanded(
              child: ListView(
                children: [
                  _drawerItem(Icons.message_outlined, 'Chat with us', () {Navigator.push(context, MaterialPageRoute(builder: (context) => const ChatSupportPage()));}),
                  _drawerItem(Icons.play_arrow, 'Watch Ad & Earn', () {
                    Navigator.pop(context); // Close drawer
                    _watchAdAndEarn();
                  }),
                  _drawerItem(Icons.info, 'About Us', () {Navigator.push(context, MaterialPageRoute(builder: (context) => const AboutUsPage()));}),
                  _drawerItem(Icons.logout, 'Logout', () async {
                    await FirebaseAuth.instance.signOut();
                    if (context.mounted) {
                      Navigator.pushAndRemoveUntil(
                        context,
                        MaterialPageRoute(builder: (_) => const AuthGate()),
                            (route) => false,
                      );
                    }
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _watchAdAndEarn() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      final currentCoins = userDoc['coins'] ?? 0;
      final currentMaxCoinsEver = userDoc['maxCoinsEver'] ?? currentCoins;
      final coinsEarned = 10;

      await saveUserData(currentCoins + coinsEarned, _localLevel, maxCoinsEver: currentMaxCoinsEver + coinsEarned);
      await saveTransaction('Watch Ad', coinsEarned, DateTime.now(), 'earned');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('+10 coins earned from watching ad!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving coins: $e')),
        );
      }
    }
  }
}

// --- UPDATED ADMIN DASHBOARD WITH STATISTICS ---

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({super.key});

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  String avatar = 'assets/default_avatar.png';
  int _selectedTab = 0;
  StreamSubscription<DocumentSnapshot>? _userSub;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _userSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((snap) {
        if (mounted && snap.exists) {
          final data = snap.data()!;
          setState(() {
            avatar = data['avatar'] ?? 'assets/default_avatar.png';
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _userSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        elevation: 10,
        shadowColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: Center(child: Image.asset('assets/title.png', height: screenHeight * 0.1)),
        actions: [
          IconButton(
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (context) => const ProfilePage()));
            },
            icon: CircleAvatar(
              backgroundImage: AssetImage(avatar),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Tab Bar
          Container(
            color: Colors.indigo.shade500,
            child: Row(
              children: [
                _buildTab(0, 'Reward Requests'),
                _buildTab(1, 'Users'),
                _buildTab(2, 'Statistics'),
              ],
            ),
          ),
          Expanded(
            child: _selectedTab == 0
                ? const RewardRequestsTab()
                : _selectedTab == 1
                ? const UsersTab()
                : const StatisticsTab(),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(int index, String title) {
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedTab = index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: _selectedTab == index ? Colors.indigo.shade700 : Colors.transparent,
            border: Border(
              bottom: BorderSide(
                color: _selectedTab == index ? Colors.white : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontWeight: _selectedTab == index ? FontWeight.bold : FontWeight.normal,
              fontSize: 16,
            ),
          ),
        ),
      ),
    );
  }
}

// --- Reward Requests Tab ---

class RewardRequestsTab extends StatefulWidget {
  const RewardRequestsTab({super.key});

  @override
  State<RewardRequestsTab> createState() => _RewardRequestsTabState();
}

class _RewardRequestsTabState extends State<RewardRequestsTab> {
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('reward_requests')
          .orderBy('requestedAt', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final requests = snapshot.data!.docs;

        if (requests.isEmpty) {
          return const Center(
            child: Text(
              'No reward requests yet',
              style: TextStyle(fontSize: 18, color: Colors.white),
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: requests.length,
          itemBuilder: (context, index) {
            final request = requests[index];
            final data = request.data() as Map<String, dynamic>;
            return _buildRequestCard(request.id, data);
          },
        );
      },
    );
  }

  Widget _buildRequestCard(String requestId, Map<String, dynamic> data) {
    final userName = data['userName'] ?? 'Unknown User';
    final userEmail = data['userEmail'] ?? 'No Email';
    final rewardName = data['rewardName'] ?? 'Unknown Reward';
    final coinsSpent = data['coinsSpent'] ?? 0;
    final amount = data['amount'] ?? 0;
    final status = data['status'] ?? 'pending';
    final requestedAt = data['requestedAt'] != null
        ? (data['requestedAt'] as Timestamp).toDate()
        : DateTime.now();
    final processedAt = data['processedAt'] != null
        ? (data['processedAt'] as Timestamp).toDate()
        : null;

    Color statusColor = Colors.orange;
    String statusText = 'Pending';
    if (status == 'approved') {
      statusColor = Colors.green;
      statusText = 'Approved';
    } else if (status == 'rejected') {
      statusColor = Colors.red;
      statusText = 'Rejected';
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    rewardName,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.indigo,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: statusColor.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: statusColor),
                  ),
                  child: Text(
                    statusText,
                    style: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildDetailRow('User:', '$userName ($userEmail)'),
            _buildDetailRow('Amount:', '₹$amount'),
            _buildDetailRow('Coins Spent:', '$coinsSpent coins'),
            _buildDetailRow('Requested:', _formatDate(requestedAt)),
            if (processedAt != null)
              _buildDetailRow('Processed:', _formatDate(processedAt)),
            const SizedBox(height: 16),
            if (status == 'pending')
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade600,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _processRequest(requestId, 'approved', userName, userEmail, rewardName, amount),
                      child: const Text('Approve'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red.shade600,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _processRequest(requestId, 'rejected', userName, userEmail, rewardName, amount),
                      child: const Text('Reject'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: Colors.grey,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year} ${date.hour}:${date.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _processRequest(
      String requestId,
      String status,
      String userName,
      String userEmail,
      String rewardName,
      int amount
      ) async {
    try {
      // Update request status
      await FirebaseFirestore.instance.collection('reward_requests').doc(requestId).update({
        'status': status,
        'processedAt': Timestamp.now(),
        'processedBy': FirebaseAuth.instance.currentUser?.uid,
      });

      // Show success message
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Request $status successfully!'),
            backgroundColor: status == 'approved' ? Colors.green : Colors.red,
          ),
        );
      }

    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to process request: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }
}

// --- Users Tab ---

class UsersTab extends StatefulWidget {
  const UsersTab({super.key});

  @override
  State<UsersTab> createState() => _UsersTabState();
}

class _UsersTabState extends State<UsersTab> {
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .orderBy('coins', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final users = snapshot.data!.docs;

        if (users.isEmpty) {
          return const Center(
            child: Text(
              'No users found',
              style: TextStyle(fontSize: 18, color: Colors.white),
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: users.length,
          itemBuilder: (context, index) {
            final user = users[index];
            final data = user.data() as Map<String, dynamic>;
            return _buildUserCard(user.id, data);
          },
        );
      },
    );
  }

  Widget _buildUserCard(String userId, Map<String, dynamic> data) {
    final displayName = data['displayName'] ?? 'Anonymous';
    final email = data['email'] ?? 'No Email';
    final coins = data['coins'] ?? 0;
    final level = data['level'] ?? 0;
    final isAdmin = data['isAdmin'] ?? false;
    final avatar = data['avatar'] ?? 'assets/default_avatar.png';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 2,
      child: ListTile(
        leading: CircleAvatar(
          backgroundImage: AssetImage(avatar),
        ),
        title: Text(
          displayName,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(email),
            Text('Level $level • $coins coins'),
          ],
        ),
        trailing: isAdmin
            ? Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.purple.shade100,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Text(
            'Admin',
            style: TextStyle(
              color: Colors.purple,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        )
            : null,
      ),
    );
  }
}

// --- Statistics Tab ---

class StatisticsTab extends StatefulWidget {
  const StatisticsTab({super.key});

  @override
  State<StatisticsTab> createState() => _StatisticsTabState();
}

class _StatisticsTabState extends State<StatisticsTab> {
  int totalUsers = 0;
  num totalCoins = 0;
  int pendingRequests = 0;
  int approvedRequests = 0;
  int rejectedRequests = 0;
  int totalGamesPlayed = 0;
  int totalRewardsRedeemed = 0;

  @override
  void initState() {
    super.initState();
    _loadStatistics();
  }

  Future<void> _loadStatistics() async {
    // Load users count and total coins
    final usersSnapshot = await FirebaseFirestore.instance.collection('users').get();
    setState(() {
      totalUsers = usersSnapshot.docs.length;
      totalCoins = usersSnapshot.docs.fold(0, (sum, doc) => sum + (doc['coins'] ?? 0));
    });

    // Load reward requests statistics
    final requestsSnapshot = await FirebaseFirestore.instance.collection('reward_requests').get();
    setState(() {
      pendingRequests = requestsSnapshot.docs.where((doc) => doc['status'] == 'pending').length;
      approvedRequests = requestsSnapshot.docs.where((doc) => doc['status'] == 'approved').length;
      rejectedRequests = requestsSnapshot.docs.where((doc) => doc['status'] == 'rejected').length;
      totalRewardsRedeemed = approvedRequests;
    });

    // Load games statistics
    try {
      final gamesSnapshot = await FirebaseFirestore.instance.collection('games').get();
      setState(() {
        totalGamesPlayed = gamesSnapshot.docs.length;
      });
    } catch (e) {
      print('Error loading games statistics: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.all(screenWidth * 0.04),
        child: Column(
          children: [
            // Total Users Card
            _buildStatCard(
              'Total Users',
              totalUsers.toString(),
              Icons.people,
              Colors.blue,
            ),
            SizedBox(height: screenWidth * 0.04),
            // Total Coins Card
            _buildStatCard(
              'Total Coins in System',
              totalCoins.toString(),
              Icons.monetization_on,
              Colors.green,
            ),
            SizedBox(height: screenWidth * 0.04),
            // Games Played Card
            _buildStatCard(
              'Total Games Played',
              totalGamesPlayed.toString(),
              Icons.games,
              Colors.orange,
            ),
            SizedBox(height: screenWidth * 0.04),
            // Rewards Redeemed Card
            _buildStatCard(
              'Rewards Redeemed',
              totalRewardsRedeemed.toString(),
              Icons.card_giftcard,
              Colors.purple,
            ),
            SizedBox(height: screenWidth * 0.04),
            // Reward Requests Summary
            Card(
              elevation: 4,
              child: Padding(
                padding: EdgeInsets.all(screenWidth * 0.04),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Reward Requests',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.indigo,
                      ),
                    ),
                    SizedBox(height: screenWidth * 0.02),
                    _buildRequestStat('Pending', pendingRequests, Colors.orange),
                    _buildRequestStat('Approved', approvedRequests, Colors.green),
                    _buildRequestStat('Rejected', rejectedRequests, Colors.red),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatCard(String title, String value, IconData icon, Color color) {
    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: color.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      color: Colors.grey,
                    ),
                  ),
                  Text(
                    value,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: Colors.indigo,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRequestStat(String status, int count, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              status,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          Text(
            count.toString(),
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: color,
              fontSize: 16,
            ),
          ),
        ],
      ),
    );
  }
}

// --- ABOUT US PAGE ---

class AboutUsPage extends StatelessWidget {
  const AboutUsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade100,
      appBar: AppBar(
        title: const Text('About Us'),
        backgroundColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(screenWidth * 0.05),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(height: screenHeight * 0.02),
            const Text(
              'Welcome to TaskJoy!',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Colors.indigo),
            ),
            SizedBox(height: screenHeight * 0.05),
            _buildInfoCard(
              Icons.games,
              'Play & Earn',
              'Enjoy fun games while earning coins for your achievements and victories.',
            ),
            SizedBox(height: screenHeight * 0.04),
            _buildInfoCard(
              Icons.card_giftcard,
              'Redeem Rewards',
              'Convert your hard-earned coins into real gift cards from popular platforms.',
            ),
            SizedBox(height: screenHeight * 0.04),
            _buildInfoCard(
              Icons.leaderboard,
              'Compete & Grow',
              'Climb the leaderboard and compete with players worldwide.',
            ),
            SizedBox(height: screenHeight * 0.075),
            const Text(
              'Our Mission',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.indigo),
            ),
            SizedBox(height: screenHeight * 0.03),
            const Text(
              'At TaskJoy, we believe in making gaming rewarding and social. '
                  'Our platform combines the thrill of competitive gaming with tangible rewards.',
              style: TextStyle(fontSize: 16, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoCard(IconData icon, String title, String description) {
    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(icon, size: 40, color: Colors.indigo),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text(description, style: TextStyle(color: Colors.grey.shade700)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
// --- GAME PAGE WITH MULTIPLAYER MATCHMAKING ---

class GamePage extends StatefulWidget {
  final String gameId;

  const GamePage({super.key, required this.gameId});

  @override
  State<GamePage> createState() => _GamePageState();
}

class _GamePageState extends State<GamePage> {
  String avatar = 'assets/default_avatar.png';
  Map<String, String> playerNames = {};
  Map<String, String> playerAvatars = {};
  Timer? _timer;
  final TextEditingController _guessCtrl = TextEditingController();
  StreamSubscription<DocumentSnapshot>? _userSub;

  final List<String> words = [
    'apple', 'house', 'car', 'tree', 'dog', 'cat', 'sun', 'moon', 'star', 'flower',
    'bird', 'fish', 'book', 'phone', 'computer', 'chair', 'table', 'door', 'window', 'lamp',
    'elephant', 'guitar', 'mountain', 'pizza', 'robot', 'castle', 'dragon', 'rainbow', 'volcano', 'waterfall',
    'bicycle', 'ocean', 'forest', 'river', 'cloud', 'butterfly', 'lion', 'tiger', 'bear', 'snake',
    'airplane', 'train', 'boat', 'bridge', 'city', 'farm', 'garden', 'school', 'hospital', 'library'
  ];
  int remainingTime = 60;
  String? hint;
  String? drawer;
  String? word;
  List<String>? wordOptions;
  String selectedTool = 'pencil';
  Color _currentColor = Colors.black;
  bool hasGuessedCorrect = false;
  bool _navigated = false;

  // Local state variables
  int _localCoins = 0;
  int _localLevel = 0;
  int _localMaxCoinsEver = 0;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _userSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((snap) {
        if (mounted && snap.exists) {
          final data = snap.data()!;
          setState(() {
            _localCoins = data['coins'] ?? 0;
            _localMaxCoinsEver = data['maxCoinsEver'] ?? _localCoins;
            _localLevel = (_localMaxCoinsEver / 100).floor();
            avatar = data['avatar'] ?? 'assets/default_avatar.png';
          });
        }
      });
      _loadUserData(uid);
      _loadPlayerData();
      _startTimer();
    }
  }
  Future<void> _clearBoard() async {
    final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
    final strokes = await gameRef.collection('strokes').get();

    final batch = FirebaseFirestore.instance.batch();
    for (var doc in strokes.docs) {
      batch.delete(doc.reference);
    }
    await batch.commit();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Board cleared!')),
      );
    }
  }

  @override
  void dispose() {
    _userSub?.cancel();
    _timer?.cancel();
    _guessCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadUserData(String uid) async {
    final userSnap = await FirebaseFirestore.instance.collection('users').doc(uid).get();
    if (userSnap.exists && mounted) {
      setState(() {
        avatar = userSnap['avatar'] ?? 'assets/default_avatar.png';
      });
    }
  }

  Future<void> _loadPlayerData() async {
    final gameSnap = await FirebaseFirestore.instance.collection('games').doc(widget.gameId).get();
    if (gameSnap.exists) {
      final players = List<String>.from(gameSnap['players'] ?? []);
      for (var p in players) {
        final userSnap = await FirebaseFirestore.instance.collection('users').doc(p).get();
        if (userSnap.exists) {
          playerNames[p] = userSnap['displayName'] ?? 'Anonymous';
          playerAvatars[p] = userSnap['avatar'] ?? 'assets/default_avatar.png';
        } else {
          playerNames[p] = 'Anonymous';
          playerAvatars[p] = 'assets/default_avatar.png';
        }
      }
      if (mounted) setState(() {});
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (timer) async {
      final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
      final gameSnap = await gameRef.get();
      final data = gameSnap.data();
      if (data == null) return;
      final state = data['state'];

      if (state == 'playing') {
        final startTime = (data['startTime'] as Timestamp?)?.toDate();
        final currentWord = data['word'] as String?;
        final currentHint = data['hint'] as String?;
        final currentDrawer = data['drawer'] as String?;
        final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
        final host = data['host'] as String;

        if (startTime != null && currentDrawer != null) {
          final elapsed = DateTime.now().difference(startTime).inSeconds;
          final newRemainingTime = max(0, 60 - elapsed);

          if (mounted) {
            setState(() {
              remainingTime = newRemainingTime;
              hint = currentHint;
              drawer = currentDrawer;
              word = currentWord;
            });
          }

          if (uid == host) {
            if (elapsed >= 60) {
              timer.cancel();
              // Award drawer if no one guessed before ending round
              await _awardDrawerForNoGuesses(gameRef, currentDrawer);
              await _endRound();
              return;
            }
            else if (elapsed >= 45 && currentWord != null && currentHint == null) {
              final newHint = _generateHint(currentWord);
              await gameRef.update({'hint': newHint});
              await gameRef.collection('guesses').add({
                'player': 'system',
                'guess': 'Hint: $newHint',
                'time': Timestamp.now(),
              });
            }
          }
        }
      } else if (state == 'ended') {
        _timer?.cancel();
      }
    });
  }

  String _generateHint(String word) {
    final chars = word.split('');
    for (int i = 1; i < chars.length; i += 2) {
      chars[i] = '_';
    }
    return chars.join(' ');
  }

  Future<void> _startGame() async {
    final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
    final gameDoc = await gameRef.get();
    final players = List<String>.from(gameDoc['players']);
    players.shuffle();
    if (players.isEmpty) return;

    await gameRef.update({
      'state': 'playing',
      'currentRound': 0,
      'rounds': players.length,
      'drawerOrder': players,
    });
    await _nextRound();
  }

  Future<void> _nextRound() async {
    await _loadPlayerData();
    final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
    final gameDoc = await gameRef.get();
    final currentRound = (gameDoc['currentRound'] as int? ?? 0) + 1;
    final rounds = gameDoc['rounds'] as int;

    if (currentRound > rounds) {
      await _endGame();
      return;
    }

    final drawerOrder = List<String>.from(gameDoc['drawerOrder']);
    final currentDrawer = drawerOrder[currentRound - 1];
    final tempWords = List<String>.from(words)..shuffle();
    final uniqueWordOptions = tempWords.take(3).toSet().toList();

    final strokes = await gameRef.collection('strokes').get();
    for (var doc in strokes.docs) {
      await doc.reference.delete();
    }

    await gameRef.update({
      'currentRound': currentRound,
      'drawer': currentDrawer,
      'wordOptions': uniqueWordOptions,
      'word': null,
      'startTime': Timestamp.now(),
      'hint': null,
      'wrongCount': 0,
      'correctGuessers': [],
    });

    final drawerName = playerNames[currentDrawer] ?? 'Anonymous';
    await gameRef.collection('guesses').add({
      'player': 'system',
      'guess': 'Round $currentRound started! Drawer: $drawerName',
      'time': Timestamp.now(),
    });

    if (mounted) {
      setState(() {
        drawer = currentDrawer;
        wordOptions = uniqueWordOptions;
        word = null;
        hasGuessedCorrect = false;
        selectedTool = 'pencil';
        _currentColor = Colors.black;
      });
      _guessCtrl.clear();
      _startTimer();
    }
  }

  Future<void> _chooseWord(String selectedWord) async {
    final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
    await gameRef.update({
      'word': selectedWord,
      'wordOptions': null,
      'startTime': Timestamp.now(),
    });
    await gameRef.collection('guesses').add({
      'player': 'system',
      'guess': 'Drawing started!',
      'time': Timestamp.now(),
    });
    if (mounted) setState(() => word = selectedWord);
  }

  Future<void> _submitGuess(String guess) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final guesserName = playerNames[uid] ?? 'Anonymous';
    final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
    final gameDoc = await gameRef.get();
    final data = gameDoc.data()!;
    final correctWord = data['word'] as String?;
    final correctGuessers = List<String>.from(data['correctGuessers'] ?? []);
    final startTime = (data['startTime'] as Timestamp?)?.toDate();
    final drawerUid = data['drawer'] as String?;

    if (correctWord == null || startTime == null || drawerUid == null) {
      if (mounted) _guessCtrl.clear();
      return;
    }

    if (correctGuessers.contains(uid)) {
      if (mounted) _guessCtrl.clear();
      return;
    }

    if (guess.toLowerCase() == correctWord.toLowerCase()) {
      final elapsed = DateTime.now().difference(startTime).inSeconds;

      // Updated scoring: Base points start at 40 instead of 20
      int basePoints = elapsed < 30 ? 80 : 40; // Changed from 40/20 to 80/40
      int points = (basePoints / pow(2, correctGuessers.length + 1)).floor();

      await gameRef.update({
        'scores.$uid': FieldValue.increment(points),
        'correctGuessers': FieldValue.arrayUnion([uid]),
      });

      await gameRef.collection('guesses').add({
        'player': 'system',
        'guess': '$guesserName guessed correctly! (+$points points)',
        'time': Timestamp.now(),
      });

      if (mounted) setState(() => hasGuessedCorrect = true);

      final playerCount = List<String>.from(data['players']).length;
      final newCorrectGuessersCount = correctGuessers.length + 1;

      // Award drawer if no one guessed correctly by the end
      if (newCorrectGuessersCount == playerCount - 1) {
        // Check if this is the last possible guesser
        final remainingTime = max(0, 60 - elapsed);
        if (remainingTime <= 10) { // If very little time left, award drawer
          await _awardDrawerForNoGuesses(gameRef, drawerUid);
        }
      }

    } else {
      await gameRef.collection('guesses').add({
        'player': uid,
        'guess': guess,
        'time': Timestamp.now(),
      });
    }

    if (mounted) _guessCtrl.clear();
  }

  Future<void> _awardDrawerForNoGuesses(DocumentReference gameRef, String drawerUid) async {
    final gameDoc = await gameRef.get();
    final data = gameDoc.data()! as Map<String, dynamic>; // Explicitly cast to Map
    final correctGuessers = List<String>.from(data['correctGuessers'] ?? []);

    // If no one guessed correctly, award 40 points to drawer
    if (correctGuessers.isEmpty) {
      await gameRef.update({
        'scores.$drawerUid': FieldValue.increment(40),
      });

      final drawerName = playerNames[drawerUid] ?? 'The drawer';
      await gameRef.collection('guesses').add({
        'player': 'system',
        'guess': '🎨 $drawerName gets 40 points - no one guessed the word!',
        'time': Timestamp.now(),
      });
    }
  }

  Future<void> _endRound() async {
    final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
    final gameDoc = await gameRef.get();
    final currentRound = gameDoc['currentRound'] as int;
    final rounds = gameDoc['rounds'] as int;
    final correctWord = gameDoc['word'] as String?;

    // Show correct word to all players
    if (correctWord != null) {
      await gameRef.collection('guesses').add({
        'player': 'system',
        'guess': '🎯 The correct word was: "$correctWord"',
        'time': Timestamp.now(),
      });
    }

    // Show dialog with correct word
    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Round Ended!'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.emoji_events, size: 60, color: Colors.amber),
              const SizedBox(height: 16),
              Text(
                correctWord != null
                    ? 'The word was: "$correctWord"'
                    : 'Round completed!',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Get ready for the next round!',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                _timer?.cancel();
                if (currentRound < rounds) {
                  _nextRound();
                } else {
                  _endGame();
                }
              },
              child: const Text('Continue'),
            ),
          ],
        ),
      );
    } else {
      _timer?.cancel();
      if (currentRound < rounds) {
        await _nextRound();
      } else {
        await _endGame();
      }
    }
  }

  Future<void> _endGame() async {
    _timer?.cancel();
    final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
    final gameDoc = await gameRef.get();
    final scores = Map<String, dynamic>.from(gameDoc['scores'] ?? {});

    // Find the maximum score
    final maxScore = scores.values.isEmpty ? 0 : scores.values.reduce((a, b) => a > b ? a : b);

    // Find all players with the maximum score
    final winners = scores.entries.where((e) => e.value == maxScore && maxScore > 0).map((e) => e.key).toList();

    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    bool isDraw = winners.length > 1 && maxScore > 0; // Multiple players have same max score

    if (!isDraw && winners.isNotEmpty) {
      // Single winner - award coins
      for (var winner in winners) {
        final userDoc = await FirebaseFirestore.instance.collection('users').doc(winner).get();
        final currentCoins = userDoc['coins'] ?? 0;
        final currentMaxCoinsEver = userDoc['maxCoinsEver'] ?? currentCoins;
        final newCoins = currentCoins + 100;
        final newMaxCoinsEver = max(currentMaxCoinsEver, newCoins);
        final newLevel = (newMaxCoinsEver / 100).floor();

        await saveUserData(newCoins, newLevel, maxCoinsEver: newMaxCoinsEver.toInt());
        await saveTransaction('Scribble Game Win', 100, DateTime.now(), 'earned');
      }
    }

    await gameRef.update({'state': 'ended'});

    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isDraw) ...[
                const Icon(Icons.handshake, size: 80, color: Colors.blue),
                const SizedBox(height: 16),
                const Text(
                  'Game Draw!',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.blue),
                ),
                const SizedBox(height: 8),
                Text(
                  'Both players scored $maxScore points!\nNo coins awarded for draws.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16),
                ),
              ] else if (winners.isNotEmpty && currentUid == winners.first) ...[
                Lottie.asset(
                  'assets/trophy.json',
                  height: 100,
                  repeat: false,
                  errorBuilder: (context, error, stackTrace) {
                    return const Icon(Icons.emoji_events, size: 100, color: Colors.yellowAccent);
                  },
                ),
                const SizedBox(height: 16),
                const Text(
                  'Congratulations!\n100 coins added to your account!',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16),
                ),
              ] else if (winners.isNotEmpty) ...[
                const Icon(Icons.emoji_events_outlined, size: 80, color: Colors.grey),
                const SizedBox(height: 16),
                const Text(
                  'Game Over!',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  '${playerNames[winners.first] ?? 'Opponent'} won with $maxScore points!',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16),
                ),
              ] else ...[
                const Icon(Icons.error_outline, size: 80, color: Colors.grey),
                const SizedBox(height: 16),
                const Text(
                  'Game Ended',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'No winners this game.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (context) => const GamesSelectionPage()),
                );
              },
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _openColorPicker() async {
    final selected = await showDialog<Color>(
      context: context,
      builder: (context) => const ColorPickerModal(),
    );
    if (selected != null && mounted) {
      setState(() {
        _currentColor = selected;
        selectedTool = 'pencil';
      });
    }
  }

  Widget _buildPlayerList(Map<String, dynamic> scores, List<String> players, String? leader) {
    return Container(
      padding: const EdgeInsets.all(8.0),
      decoration: BoxDecoration(
        color: Colors.indigo.shade100,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Players:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          Expanded(
            child: ListView.builder(
              itemCount: players.length,
              itemBuilder: (ctx, i) {
                final p = players[i];
                final score = scores[p] ?? 0;
                final name = playerNames[p] ?? 'Loading...';
                final av = playerAvatars[p] ?? 'assets/default_avatar.png';
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4.0),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundImage: AssetImage(av),
                        backgroundColor: p == leader ? Colors.yellow.shade100 : null,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(name, style: TextStyle(fontSize: 12, color: Colors.indigo.shade900))),
                      Text('$score', style: TextStyle(fontSize: 12, color: p == leader ? Colors.black : Colors.black)),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolButton(String toolName, IconData icon, Color color, VoidCallback onTap) {
    final isSelected = selectedTool == toolName;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? color.withOpacity(0.2) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: isSelected ? Border.all(color: color, width: 2) : Border.all(color: Colors.grey.shade300),
        ),
        child: Icon(
          icon,
          color: color,
          size: toolName == 'clear' ? 24 : 20,
        ),
      ),
    );
  }

  Widget _buildWaitingLobby(List<String> players) {
    final currentUser = FirebaseAuth.instance.currentUser;
    final currentUserId = currentUser?.uid ?? '';

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Text(
          'Waiting for Players...',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        const SizedBox(height: 30),

        // VS Battle Display
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Player 1 (You)
            Column(
              children: [
                CircleAvatar(
                  radius: 40,
                  backgroundImage: AssetImage(avatar),
                  backgroundColor: Colors.indigo.shade600,
                ),
                const SizedBox(height: 10),
                Text(
                  playerNames[currentUserId] ?? 'You',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                const Text(
                  'You',
                  style: TextStyle(fontSize: 14, color: Colors.white70),
                ),
              ],
            ),

            // VS Text
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'VS',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.bold,
                  color: Colors.red.shade400,
                  shadows: [
                    Shadow(
                      blurRadius: 10,
                      color: Colors.red.shade400,
                    ),
                  ],
                ),
              ),
            ),

            // Player 2 (Opponent or Waiting)
            Column(
              children: [
                if (players.length > 1)
                  CircleAvatar(
                    radius: 40,
                    backgroundImage: AssetImage(playerAvatars[players.firstWhere((p) => p != currentUserId)] ?? 'assets/default_avatar.png'),
                    backgroundColor: Colors.indigo.shade600,
                  )
                else
                  Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.person, size: 40, color: Colors.grey),
                  ),
                const SizedBox(height: 10),
                if (players.length > 1)
                  Text(
                    playerNames[players.firstWhere((p) => p != currentUserId)] ?? 'Opponent',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                  )
                else
                  const Text(
                    'Waiting...',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white70),
                  ),
                Text(
                  players.length > 1 ? 'Opponent' : 'Searching',
                  style: TextStyle(fontSize: 14, color: Colors.white70),
                ),
              ],
            ),
          ],
        ),

        const SizedBox(height: 40),

        // Game Info
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.indigo.shade100,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              const Text(
                'Game Ready When:',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.indigo),
              ),
              const SizedBox(height: 10),
              Text(
                '• 2 Players Connected',
                style: TextStyle(fontSize: 14, color: Colors.indigo.shade800),
              ),
              Text(
                '• Host Starts the Game',
                style: TextStyle(fontSize: 14, color: Colors.indigo.shade800),
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        // Start Game Button (only for host)
        if (currentUserId == players.first && players.length >= 2)
          ElevatedButton(
            onPressed: _startGame,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green.shade600,
              padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
            child: const Text(
              'Start Game',
              style: TextStyle(fontSize: 18, color: Colors.white),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        elevation: 6,
        title: Text('Game ${widget.gameId}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        actions: [
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: CircleAvatar(backgroundImage: AssetImage(avatar)),
          ),
        ],
      ),
      body: StreamBuilder<DocumentSnapshot>(
        stream: FirebaseFirestore.instance.collection('games').doc(widget.gameId).snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData || !snapshot.data!.exists) {
            return const Center(child: Text('Game not found', style: TextStyle(fontSize: 18, color: Colors.white)));
          }
          final data = snapshot.data!.data() as Map<String, dynamic>;
          final state = data['state'] as String;

          final players = List<String>.from(data['players'] ?? []);
          final host = data['host'] as String;
          final scores = Map<String, dynamic>.from(data['scores'] ?? {});
          final maxScore = scores.values.isEmpty ? 0 : scores.values.reduce((a, b) => a > b ? a : b);
          final leader = scores.entries.firstWhere((e) => e.value == maxScore, orElse: () => const MapEntry('', 0)).key;

          if (state == 'waiting' || state == 'lobby') {
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              await _loadPlayerData();
            });
            return _buildWaitingLobby(players);
          } else if (state == 'ended') {
            if (!_navigated) {
              _navigated = true;
              Future.delayed(const Duration(seconds: 3), () {
                if (mounted) {
                  Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const GamesSelectionPage()));
                }
              });
            }
            return const Center(child: Text('Game Ended!', style: TextStyle(fontSize: 24, color: Colors.white)));
          } else {
            final currentDrawer = data['drawer'] as String?;
            final currentWord = data['word'] as String?;
            final currentWordOptions = List<String>.from(data['wordOptions'] ?? []);

            return SingleChildScrollView(
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.indigo.shade600, Colors.blue.shade400],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(20)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Round ${data['currentRound']} / ${data['rounds']}',
                            style: const TextStyle(fontSize: 18, color: Colors.white, fontWeight: FontWeight.bold)),
                        Text('Time: $remainingTime s',
                            style: const TextStyle(fontSize: 18, color: Colors.white, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  if (hint != null)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text('Hint: $hint',
                          style: TextStyle(fontSize: 16, color: Colors.red.shade700, fontWeight: FontWeight.bold)),
                    ),
                  if (uid == currentDrawer && currentWord == null && currentWordOptions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: currentWordOptions.map((w) => ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.indigo.shade600,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => _chooseWord(w),
                          child: Text(w, style: const TextStyle(fontSize: 16, color: Colors.white)),
                        )).toList(),
                      ),
                    ),
                  Container(
                    margin: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(color: Colors.grey.shade300, blurRadius: 6, offset: const Offset(0, 3)),
                      ],
                    ),
                    child: Column(
                      children: [
                        SizedBox(
                          height: screenHeight * 0.5,
                          child: DrawingBoard(
                            gameId: widget.gameId,
                            isDrawer: uid == currentDrawer && currentWord != null,
                            color: selectedTool == 'erase' ? Colors.white : _currentColor,
                            thickness: selectedTool == 'erase' ? 20.0 : 5.0,
                            isErase: selectedTool == 'erase',
                            isFill: selectedTool == 'fill',
                          ),
                        ),
                        if (uid == currentDrawer && currentWord != null)
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _buildToolButton(
                                    'pencil',
                                    Icons.brush,
                                    Colors.blue.shade700,
                                        () => setState(() {
                                      selectedTool = 'pencil';
                                      _currentColor = Colors.black;
                                    })
                                ),
                                const SizedBox(width: 8),
                                _buildToolButton(
                                    'color',
                                    Icons.color_lens,
                                    _currentColor,
                                    _openColorPicker
                                ),
                                const SizedBox(width: 8),
                                _buildToolButton(
                                    'fill',
                                    Icons.format_paint,
                                    Colors.green.shade700,
                                        () => setState(() => selectedTool = 'fill')
                                ),
                                const SizedBox(width: 8),
                                _buildToolButton(
                                    'clear',
                                    Icons.cleaning_services,
                                    Colors.red.shade700,
                                    _clearBoard
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: screenHeight * 0.25,
                          child: _buildPlayerList(scores, players, leader),
                        ),
                      ),
                      Expanded(
                        child: SizedBox(
                          height: screenHeight * 0.25,
                          child: Container(
                            margin: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.indigo.shade50,
                              border: Border.all(color: Colors.indigo.shade300, width: 2),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                const Text('Chat', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                                Expanded(
                                  child: StreamBuilder<QuerySnapshot>(
                                    stream: FirebaseFirestore.instance
                                        .collection('games')
                                        .doc(widget.gameId)
                                        .collection('guesses')
                                        .orderBy('time')
                                        .snapshots(),
                                    builder: (context, snap) {
                                      if (!snap.hasData) return const SizedBox();
                                      return ListView.builder(
                                        reverse: true,
                                        padding: const EdgeInsets.all(8),
                                        itemCount: snap.data!.docs.length,
                                        itemBuilder: (ctx, i) {
                                          final g = snap.data!.docs[snap.data!.docs.length - 1 - i].data() as Map<String, dynamic>;
                                          final player = g['player'] as String;
                                          final guess = g['guess'] as String;
                                          final name = player == 'system' ? 'System' : (playerNames[player] ?? 'Anonymous');
                                          return Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 4),
                                            child: Text(
                                              '$name: $guess',
                                              style: TextStyle(
                                                fontSize: 14,
                                                color: player == 'system' ? Colors.grey.shade700 : Colors.black,
                                                fontStyle: player == 'system' ? FontStyle.italic : FontStyle.normal,
                                              ),
                                            ),
                                          );
                                        },
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (uid != drawer && !hasGuessedCorrect)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: TextField(
                        controller: _guessCtrl,
                        onSubmitted: _submitGuess,
                        decoration: InputDecoration(
                          labelText: 'Guess the word',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                          filled: true,
                          fillColor: Colors.indigo.shade50,
                        ),
                      ),
                    ),
                ],
              ),
            );
          }
        },
      ),
    );
  }
}

// --- DRAWING BOARD ---

class Stroke {
  final List<Offset> points;
  final Color color;
  final double thickness;
  final bool isErase;
  final bool isFill;

  Stroke({required this.points, this.color = Colors.black, this.thickness = 5.0, this.isErase = false, this.isFill = false});
}

class DrawingBoard extends StatefulWidget {
  final String gameId;
  final bool isDrawer;
  final Color color;
  final double thickness;
  final bool isErase;
  final bool isFill;

  const DrawingBoard({
    super.key,
    required this.gameId,
    required this.isDrawer,
    this.color = Colors.black,
    this.thickness = 5.0,
    this.isErase = false,
    this.isFill = false,
  });

  @override
  State<DrawingBoard> createState() => _DrawingBoardState();
}

class _DrawingBoardState extends State<DrawingBoard> {
  List<Stroke> strokes = [];
  Stroke? currentStroke;
  String? gameState;
  Size? canvasSize;

  @override
  void initState() {
    super.initState();
    FirebaseFirestore.instance.collection('games').doc(widget.gameId).snapshots().listen((snap) {
      if (snap.exists && mounted) {
        setState(() {
          gameState = snap['state'] as String?;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    bool isLocked = gameState != 'playing' || !widget.isDrawer;

    return LayoutBuilder(
      builder: (context, constraints) {
        canvasSize = Size(constraints.maxWidth, constraints.maxHeight);
        return StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance
              .collection('games')
              .doc(widget.gameId)
              .collection('strokes')
              .orderBy('time')
              .snapshots(),
          builder: (context, snapshot) {
            // Clear local strokes when Firebase strokes are empty (after clear)
            if (snapshot.hasData && snapshot.data!.docs.isEmpty) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  setState(() {
                    strokes = [];
                  });
                }
              });
            }

            if (snapshot.hasError) {
              return Center(child: Text('Error loading strokes: ${snapshot.error}'));
            }

            if (snapshot.hasData) {
              strokes = snapshot.data!.docs.map((d) {
                final data = d.data() as Map<String, dynamic>;
                final pointsList = (data['points'] as List).map((p) {
                  final pointMap = p as Map<String, dynamic>;
                  return Offset(pointMap['x'] as double, pointMap['y'] as double);
                }).toList();
                return Stroke(
                  points: pointsList,
                  color: Color(data['color']),
                  thickness: data['thickness'],
                  isErase: data['isErase'],
                  isFill: data['isFill'] ?? false,
                );
              }).toList();
            }

            return GestureDetector(
              onPanStart: isLocked || canvasSize == null
                  ? null
                  : (details) {
                if (_isWithinCanvas(details.localPosition) && !widget.isFill) {
                  setState(() {
                    currentStroke = Stroke(
                      points: [details.localPosition],
                      color: widget.color,
                      thickness: widget.thickness,
                      isErase: widget.isErase,
                      isFill: false,
                    );
                  });
                }
              },
              onPanUpdate: isLocked || canvasSize == null || widget.isFill
                  ? null
                  : (details) {
                if (_isWithinCanvas(details.localPosition) && currentStroke != null) {
                  setState(() {
                    currentStroke?.points.add(details.localPosition);
                  });
                }
              },
              onPanEnd: isLocked || canvasSize == null
                  ? null
                  : (details) async {
                if (widget.isFill) {
                  final pointsList = [{'x': details.localPosition.dx, 'y': details.localPosition.dy}];
                  try {
                    await FirebaseFirestore.instance
                        .collection('games')
                        .doc(widget.gameId)
                        .collection('strokes')
                        .add({
                      'points': pointsList,
                      'color': widget.color.value,
                      'thickness': 0.0,
                      'isErase': false,
                      'isFill': true,
                      'time': Timestamp.now(),
                    });
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Failed to save stroke: $e')),
                      );
                    }
                  }

                } else if (currentStroke != null && currentStroke!.points.isNotEmpty) {
                  final pointsList = currentStroke!.points.map((o) => {'x': o.dx, 'y': o.dy}).toList();
                  try {
                    await FirebaseFirestore.instance
                        .collection('games')
                        .doc(widget.gameId)
                        .collection('strokes')
                        .add({
                      'points': pointsList,
                      'color': widget.color.value,
                      'thickness': widget.thickness,
                      'isErase': widget.isErase,
                      'isFill': false,
                      'time': Timestamp.now(),
                    });
                    if (mounted) {
                      setState(() {
                        currentStroke = null;
                      });
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Failed to save stroke: $e')),
                      );
                    }
                  }
                }
              },
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.grey),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: CustomPaint(
                  painter: DrawingPainter(
                    strokes: [...strokes, if (currentStroke != null) currentStroke!],
                    canvasSize: canvasSize!,
                  ),
                  size: canvasSize ?? const Size(0, 0),
                ),
              ),
            );
          },
        );
      },
    );
  }

  bool _isWithinCanvas(Offset position) {
    return canvasSize != null &&
        position.dx >= 0 &&
        position.dx <= canvasSize!.width &&
        position.dy >= 0 &&
        position.dy <= canvasSize!.height;
  }
}

class DrawingPainter extends CustomPainter {
  final List<Stroke> strokes;
  final Size canvasSize;

  DrawingPainter({required this.strokes, required this.canvasSize});

  @override
  void paint(Canvas canvas, Size size) {
    Color? fillColor;
    for (var stroke in strokes) {
      if (stroke.isFill) {
        fillColor = stroke.color;
      }
    }

    if (fillColor != null) {
      final fillPaint = Paint()
        ..color = fillColor
        ..style = PaintingStyle.fill;
      canvas.drawRect(Offset.zero & size, fillPaint);
    }

    for (var stroke in strokes) {
      if (stroke.isFill) continue;

      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.thickness
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      if (stroke.isErase) {
        paint.blendMode = fillColor == null ? BlendMode.clear : BlendMode.srcOver;
        if (fillColor != null) {
          paint.color = Colors.white;
        }
      }

      final path = Path();
      if (stroke.points.isNotEmpty) {
        path.moveTo(stroke.points[0].dx, stroke.points[0].dy);
        for (var point in stroke.points.skip(1)) {
          path.lineTo(point.dx.clamp(0, size.width), point.dy.clamp(0, size.height));
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant DrawingPainter oldDelegate) {
    return oldDelegate.strokes.length != strokes.length || oldDelegate.canvasSize != canvasSize;
  }
}

// --- COLOR PICKER MODAL ---

class ColorPickerModal extends StatelessWidget {
  const ColorPickerModal({super.key});

  final List<Color> availableColors = const [
    Colors.red,
    Colors.blue,
    Colors.green,
    Colors.yellow,
    Colors.purple,
    Colors.black,
    Colors.white,
    Colors.orange,
    Colors.blueGrey,
  ];

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Select Color'),
      content: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: availableColors.map((color) {
          return GestureDetector(
            onTap: () => Navigator.pop(context, color),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.grey, width: 1.5),
              ),
              padding: const EdgeInsets.all(1.0),
              child: CircleAvatar(
                radius: 20,
                backgroundColor: color,
              ),
            ),
          );
        }).toList(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
class ConnectFourLobbyPage extends StatefulWidget {
  const ConnectFourLobbyPage({super.key});

  @override
  State<ConnectFourLobbyPage> createState() => _ConnectFourLobbyPageState();
}

class _ConnectFourLobbyPageState extends State<ConnectFourLobbyPage> {
  String avatar = 'assets/default_avatar.png';
  StreamSubscription<DocumentSnapshot>? _userSub;
  bool loading = false;

  // Local state variables
  int _localCoins = 0;
  int _localLevel = 0;
  int _localMaxCoinsEver = 0;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _userSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((snap) {
        if (mounted && snap.exists) {
          final data = snap.data()!;
          setState(() {
            _localCoins = data['coins'] ?? 0;
            _localMaxCoinsEver = data['maxCoinsEver'] ?? _localCoins;
            _localLevel = (_localMaxCoinsEver / 100).floor();
            avatar = data['avatar'] ?? 'assets/default_avatar.png';
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _userSub?.cancel();
    super.dispose();
  }

  Future<void> _findRandomMatch() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please log in to play multiplayer.')),
        );
      }
      return;
    }

    setState(() => loading = true);

    try {
      // Check for existing waiting players
      final waitingGames = await FirebaseFirestore.instance
          .collection('games')
          .where('state', isEqualTo: 'waiting')
          .where('gameType', isEqualTo: 'connect_four')
          .limit(1)
          .get();

      String gameId;

      if (waitingGames.docs.isNotEmpty) {
        // Join existing game
        final existingGame = waitingGames.docs.first;
        gameId = existingGame.id;
        final players = List<String>.from(existingGame['players'] ?? []);

        if (!players.contains(user.uid)) {
          await FirebaseFirestore.instance.collection('games').doc(gameId).update({
            'players': FieldValue.arrayUnion([user.uid]),
            'state': 'lobby',
            'scores.${user.uid}': 0,
          });
        }
      } else {
        // Create new waiting game
        int shortId;
        bool idExists;
        do {
          shortId = 100000 + Random().nextInt(900000);
          final gameDoc = await FirebaseFirestore.instance.collection('games').doc(shortId.toString()).get();
          idExists = gameDoc.exists;
        } while (idExists);

        gameId = shortId.toString();

        // FIX: Create a flat board representation instead of nested arrays
        List<String> flatBoard = List.filled(42, ''); // 6 rows * 7 columns = 42 cells

        await FirebaseFirestore.instance.collection('games').doc(gameId).set({
          'host': user.uid,
          'players': [user.uid],
          'state': 'waiting',
          'gameType': 'connect_four',
          'createdAt': FieldValue.serverTimestamp(),
          'scores': {user.uid: 0},
          'board': flatBoard, // Use flat array instead of nested
          'rows': 6, // Store dimensions separately
          'cols': 7,
          'currentPlayer': user.uid,
        });
      }

      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ConnectFourGamePage(gameId: gameId)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to find match: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        elevation: 10,
        shadowColor: Colors.indigo.shade600,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, size: 30),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Multiplayer Connect Four', style: TextStyle(color: Colors.white)),
        actions: [
          IconButton(
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (context) => const ProfilePage()));
            },
            icon: CircleAvatar(
              backgroundImage: AssetImage(avatar),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: screenHeight,
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(screenWidth * 0.05),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.people_alt, size: 100, color: Colors.indigo),
                  SizedBox(height: screenHeight * 0.05),
                  const Text(
                    'Multiplayer Connect Four',
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  SizedBox(height: screenHeight * 0.025),
                  const Text(
                    'Play with random players worldwide!\nConnect four pieces to win and earn coins.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, color: Colors.white70),
                  ),
                  SizedBox(height: screenHeight * 0.1),
                  SizedBox(
                    width: double.infinity,
                    height: screenHeight * 0.08,
                    child: ElevatedButton(
                      onPressed: loading ? null : _findRandomMatch,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.indigo.shade600,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                      ),
                      child: loading
                          ? const CircularProgressIndicator(color: Colors.white)
                          : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.search),
                          SizedBox(width: 10),
                          Text('Find Random Match', style: TextStyle(fontSize: 18)),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: screenHeight * 0.05),
                  const Text(
                    '🎮 Match players randomly\n🏆 Earn coins for winning\n🔴🟡 Connect four pieces to win',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: Colors.white70),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
class ConnectFourGamePage extends StatefulWidget {
  final String gameId;

  const ConnectFourGamePage({super.key, required this.gameId});

  @override
  State<ConnectFourGamePage> createState() => _ConnectFourGamePageState();
}

class _ConnectFourGamePageState extends State<ConnectFourGamePage> with SingleTickerProviderStateMixin {
  String avatar = 'assets/default_avatar.png';
  Map<String, String> playerNames = {};
  Map<String, String> playerAvatars = {};
  Timer? _timer;
  StreamSubscription<DocumentSnapshot>? _userSub;
  StreamSubscription<DocumentSnapshot>? _gameSub;
  late AnimationController _animationController;
  late Animation<double> _lineAnimation;
  List<Offset> _winningLine = [];
  String? _winningPlayer;

  // Local state variables
  int _localCoins = 0;
  int _localLevel = 0;
  int _localMaxCoinsEver = 0;

  @override
  void initState() {
    super.initState();

    // Initialize animation controller
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );

    _lineAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );

    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _userSub = FirebaseFirestore.instance.collection('users').doc(uid).snapshots().listen((snap) {
        if (mounted && snap.exists) {
          final data = snap.data()!;
          setState(() {
            _localCoins = data['coins'] ?? 0;
            _localMaxCoinsEver = data['maxCoinsEver'] ?? _localCoins;
            _localLevel = (_localMaxCoinsEver / 100).floor();
            avatar = data['avatar'] ?? 'assets/default_avatar.png';
          });
        }
      });
      _loadPlayerData();
    }
  }

  // Helper method to convert flat board to 2D board
  List<List<String>> _convertTo2DBoard(List<String> flatBoard, int rows, int cols) {
    List<List<String>> board = [];
    for (int r = 0; r < rows; r++) {
      board.add(flatBoard.sublist(r * cols, (r + 1) * cols));
    }
    return board;
  }

  // Helper method to convert 2D board to flat board
  List<String> _convertToFlatBoard(List<List<String>> board2D) {
    List<String> flatBoard = [];
    for (int r = 0; r < board2D.length; r++) {
      flatBoard.addAll(board2D[r]);
    }
    return flatBoard;
  }

  @override
  void dispose() {
    _userSub?.cancel();
    _gameSub?.cancel();
    _timer?.cancel();
    _animationController.dispose();
    super.dispose();
  }

  Future<void> _loadPlayerData() async {
    final gameSnap = await FirebaseFirestore.instance.collection('games').doc(widget.gameId).get();
    if (gameSnap.exists) {
      final players = List<String>.from(gameSnap['players'] ?? []);
      for (var p in players) {
        final userSnap = await FirebaseFirestore.instance.collection('users').doc(p).get();
        if (userSnap.exists) {
          playerNames[p] = userSnap['displayName'] ?? 'Anonymous';
          playerAvatars[p] = userSnap['avatar'] ?? 'assets/default_avatar.png';
        } else {
          playerNames[p] = 'Anonymous';
          playerAvatars[p] = 'assets/default_avatar.png';
        }
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> _makeMove(int column) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
    final gameDoc = await gameRef.get();
    final data = gameDoc.data()!;

    final currentPlayerData = data['currentPlayer'];
    final currentPlayer = currentPlayerData is String ? currentPlayerData : null;
    final flatBoard = List<String>.from(data['board'] ?? []);
    final rows = data['rows'] ?? 6;
    final cols = data['cols'] ?? 7;
    final state = data['state'] as String?;

    if (state != 'playing' || currentPlayer != user.uid) return;

    // Convert flat board to 2D for easier manipulation
    List<List<String>> board = _convertTo2DBoard(flatBoard, rows, cols);

    // Find empty row in the column
    int row = -1;
    for (int r = 5; r >= 0; r--) {
      if (board[r][column].isEmpty) {
        row = r;
        break;
      }
    }

    if (row == -1) return; // Column is full

    // Update board
    final playerPiece = user.uid == data['players'][0] ? '🔴' : '🟡';
    board[row][column] = playerPiece;

    // Convert back to flat board for Firestore
    List<String> newFlatBoard = _convertToFlatBoard(board);

    // Check for winner
    final winResult = _checkWinner(board, row, column);
    final players = List<String>.from(data['players']);
    final nextPlayer = players[(players.indexOf(user.uid) + 1) % players.length];

    if (winResult != null) {
      // Game ended with a winner - show winning line
      final (winner, winningLine) = winResult;
      _winningLine = winningLine;
      _winningPlayer = user.uid;

      // Start the line animation
      _animationController.reset();
      _animationController.forward();

      // Wait for animation to complete before ending game
      Future.delayed(const Duration(milliseconds: 2000), () async {
        await gameRef.update({
          'board': newFlatBoard,
          'state': 'ended',
          'winner': user.uid,
          'scores.${user.uid}': FieldValue.increment(1),
        });
        await _awardCoins(user.uid);
      });
    } else if (_isBoardFull(board)) {
      // Game ended in draw
      await gameRef.update({
        'board': newFlatBoard,
        'state': 'ended',
        'winner': 'draw',
      });
    } else {
      // Continue game
      await gameRef.update({
        'board': newFlatBoard,
        'currentPlayer': nextPlayer,
      });
    }
  }

  (String, List<Offset>)? _checkWinner(List<List<String>> board, int row, int col) {
    final piece = board[row][col];
    if (piece.isEmpty) return null;

    // Check horizontal
    for (int c = 0; c <= 3; c++) {
      if (board[row][c] == piece &&
          board[row][c + 1] == piece &&
          board[row][c + 2] == piece &&
          board[row][c + 3] == piece) {
        final winningLine = [
          Offset(c.toDouble(), row.toDouble()),
          Offset(c + 1.toDouble(), row.toDouble()),
          Offset(c + 2.toDouble(), row.toDouble()),
          Offset(c + 3.toDouble(), row.toDouble()),
        ];
        return (piece, winningLine);
      }
    }

    // Check vertical
    for (int r = 0; r <= 2; r++) {
      if (board[r][col] == piece &&
          board[r + 1][col] == piece &&
          board[r + 2][col] == piece &&
          board[r + 3][col] == piece) {
        final winningLine = [
          Offset(col.toDouble(), r.toDouble()),
          Offset(col.toDouble(), r + 1.toDouble()),
          Offset(col.toDouble(), r + 2.toDouble()),
          Offset(col.toDouble(), r + 3.toDouble()),
        ];
        return (piece, winningLine);
      }
    }

    // Check diagonal (top-left to bottom-right)
    for (int r = 0; r <= 2; r++) {
      for (int c = 0; c <= 3; c++) {
        if (board[r][c] == piece &&
            board[r + 1][c + 1] == piece &&
            board[r + 2][c + 2] == piece &&
            board[r + 3][c + 3] == piece) {
          final winningLine = [
            Offset(c.toDouble(), r.toDouble()),
            Offset(c + 1.toDouble(), r + 1.toDouble()),
            Offset(c + 2.toDouble(), r + 2.toDouble()),
            Offset(c + 3.toDouble(), r + 3.toDouble()),
          ];
          return (piece, winningLine);
        }
      }
    }

    // Check diagonal (top-right to bottom-left)
    for (int r = 0; r <= 2; r++) {
      for (int c = 3; c < 7; c++) {
        if (board[r][c] == piece &&
            board[r + 1][c - 1] == piece &&
            board[r + 2][c - 2] == piece &&
            board[r + 3][c - 3] == piece) {
          final winningLine = [
            Offset(c.toDouble(), r.toDouble()),
            Offset(c - 1.toDouble(), r + 1.toDouble()),
            Offset(c - 2.toDouble(), r + 2.toDouble()),
            Offset(c - 3.toDouble(), r + 3.toDouble()),
          ];
          return (piece, winningLine);
        }
      }
    }

    return null;
  }

  bool _isBoardFull(List<List<String>> board) {
    for (int c = 0; c < 7; c++) {
      if (board[0][c].isEmpty) return false;
    }
    return true;
  }

  Future<void> _awardCoins(String winnerId) async {
    try {
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(winnerId).get();
      final currentCoins = userDoc['coins'] ?? 0;
      final currentMaxCoinsEver = userDoc['maxCoinsEver'] ?? currentCoins;
      final coinsEarned = 100;

      await saveUserData(currentCoins + coinsEarned, (currentMaxCoinsEver + coinsEarned) ~/ 100,
          maxCoinsEver: currentMaxCoinsEver + coinsEarned);
      await saveTransaction('Connect Four Win', coinsEarned, DateTime.now(), 'earned');
    } catch (e) {
      print('Error awarding coins: $e');
    }
  }

  Future<void> _startGame() async {
    final gameRef = FirebaseFirestore.instance.collection('games').doc(widget.gameId);
    final gameDoc = await gameRef.get();
    final players = List<String>.from(gameDoc['players'] ?? []);

    if (players.isNotEmpty) {
      await gameRef.update({
        'state': 'playing',
        'currentPlayer': players.first,
      });
    }
  }

  Future<void> _showExitConfirmation() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Exit Game?'),
        content: const Text('Are you sure you want to exit? Your progress will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Exit'),
          ),
        ],
      ),
    );

    if (result == true) {
      _exitGame();
    }
  }

  Future<void> _exitGame() async {
    _timer?.cancel();
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const GamesSelectionPage()),
          (route) => false,
    );
  }

  Widget _buildPlayerInfo(List<String> players, String? currentPlayer, Map<String, dynamic> scores) {
    final currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';

    return Container(
      padding: EdgeInsets.all(MediaQuery.of(context).size.width * 0.04),
      decoration: BoxDecoration(
        color: Colors.indigo.shade100,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          const Text(
            'Players',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.indigo),
          ),
          SizedBox(height: MediaQuery.of(context).size.height * 0.015),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: players.map((playerId) {
              final isCurrentPlayer = playerId == currentPlayer;
              final isYou = playerId == currentUserId;
              final playerName = playerNames[playerId] ?? 'Anonymous';
              final playerAvatar = playerAvatars[playerId] ?? 'assets/default_avatar.png';
              final score = scores[playerId] ?? 0;
              final playerPiece = playerId == players[0] ? '🔴' : '🟡';

              return Column(
                children: [
                  Stack(
                    children: [
                      CircleAvatar(
                        radius: 30,
                        backgroundImage: AssetImage(playerAvatar),
                      ),
                      if (isCurrentPlayer)
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: const BoxDecoration(
                              color: Colors.green,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.play_arrow, size: 12, color: Colors.white),
                          ),
                        ),
                    ],
                  ),
                  SizedBox(height: MediaQuery.of(context).size.height * 0.01),
                  Text(
                    isYou ? 'You' : 'Opponent',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    playerName,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey.shade700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    playerPiece,
                    style: const TextStyle(fontSize: 16),
                  ),
                  Text(
                    'Score: $score',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ],
              );
            }).toList(),
          ),
          SizedBox(height: MediaQuery.of(context).size.height * 0.015),
          if (currentPlayer != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.indigo.shade600,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                'Current Turn: ${playerNames[currentPlayer] ?? 'Unknown'}',
                style: const TextStyle(
                  fontSize: 14,
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCell(int row, int col, List<List<String>> board, String? currentPlayer, String state) {
    final cellValue = board[row][col];
    final isPlayable = state == 'playing' &&
        currentPlayer == FirebaseAuth.instance.currentUser?.uid &&
        (row == 5 || (row < 5 && board[row + 1][col].isNotEmpty));

    return GestureDetector(
      onTap: isPlayable ? () => _makeMove(col) : null,
      child: Container(
        margin: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: Colors.blue.shade100,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.blue.shade300, width: 2),
        ),
        child: Center(
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: cellValue.isEmpty ? Colors.white : Colors.transparent,
              shape: BoxShape.circle,
              border: cellValue.isEmpty ? Border.all(color: Colors.blue.shade200) : null,
            ),
            child: Center(
              child: Text(
                cellValue,
                style: const TextStyle(fontSize: 20),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWinningLine() {
    if (_winningLine.length != 4 || !_animationController.isAnimating) {
      return const SizedBox();
    }

    return AnimatedBuilder(
      animation: _lineAnimation,
      builder: (context, child) {
        return CustomPaint(
          painter: WinningLinePainter(
            winningLine: _winningLine,
            animationValue: _lineAnimation.value,
          ),
          size: Size(MediaQuery.of(context).size.width * 0.9, 400),
        );
      },
    );
  }

  Widget _buildWaitingLobby(List<String> players) {
    final currentUser = FirebaseAuth.instance.currentUser;
    final currentUserId = currentUser?.uid ?? '';

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Text(
          'Waiting for Players...',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        const SizedBox(height: 30),

        // VS Battle Display
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Player 1 (You)
            Column(
              children: [
                CircleAvatar(
                  radius: 40,
                  backgroundImage: AssetImage(avatar),
                  backgroundColor: Colors.indigo.shade600,
                ),
                const SizedBox(height: 10),
                Text(
                  playerNames[currentUserId] ?? 'You',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                const Text(
                  'You',
                  style: TextStyle(fontSize: 14, color: Colors.white70),
                ),
              ],
            ),

            // VS Text
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'VS',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.bold,
                  color: Colors.red.shade400,
                  shadows: [
                    Shadow(
                      blurRadius: 10,
                      color: Colors.red.shade400,
                    ),
                  ],
                ),
              ),
            ),

            // Player 2 (Opponent or Waiting)
            Column(
              children: [
                if (players.length > 1)
                  CircleAvatar(
                    radius: 40,
                    backgroundImage: AssetImage(playerAvatars[players.firstWhere((p) => p != currentUserId)] ?? 'assets/default_avatar.png'),
                    backgroundColor: Colors.indigo.shade600,
                  )
                else
                  Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.person, size: 40, color: Colors.grey),
                  ),
                const SizedBox(height: 10),
                if (players.length > 1)
                  Text(
                    playerNames[players.firstWhere((p) => p != currentUserId)] ?? 'Opponent',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                  )
                else
                  const Text(
                    'Waiting...',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white70),
                  ),
                Text(
                  players.length > 1 ? 'Opponent' : 'Searching',
                  style: TextStyle(fontSize: 14, color: Colors.white70),
                ),
              ],
            ),
          ],
        ),

        const SizedBox(height: 40),

        // Start Game Button (only for host)
        if (currentUserId == players.first && players.length >= 2)
          ElevatedButton(
            onPressed: _startGame,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green.shade600,
              padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
            child: const Text(
              'Start Game',
              style: TextStyle(fontSize: 18, color: Colors.white),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    return Scaffold(
      backgroundColor: Colors.indigo.shade200,
      appBar: AppBar(
        backgroundColor: Colors.indigo.shade600,
        elevation: 6,
        title: Text('Connect Four', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        leading: IconButton(
          icon: const Icon(Icons.exit_to_app),
          onPressed: _showExitConfirmation,
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: CircleAvatar(backgroundImage: AssetImage(avatar)),
          ),
        ],
      ),
      body: StreamBuilder<DocumentSnapshot>(
        stream: FirebaseFirestore.instance.collection('games').doc(widget.gameId).snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData || !snapshot.data!.exists) {
            return const Center(child: Text('Game not found', style: TextStyle(fontSize: 18, color: Colors.white)));
          }
          final data = snapshot.data!.data() as Map<String, dynamic>;
          final state = data['state'] as String;

          final players = List<String>.from(data['players'] ?? []);
          final scores = Map<String, dynamic>.from(data['scores'] ?? {});
          final currentPlayerData = data['currentPlayer'];
          final currentPlayer = currentPlayerData is String ? currentPlayerData : null;

          final boardData = data['board'];
          List<List<String>> board;

          if (boardData is List) {
            if (boardData.isNotEmpty && boardData.first is String) {
              final flatBoard = List<String>.from(boardData);
              final rows = data['rows'] ?? 6;
              final cols = data['cols'] ?? 7;
              board = _convertTo2DBoard(flatBoard, rows, cols);
            } else {
              try {
                board = List<List<String>>.from(boardData.map((row) => List<String>.from(row)));
              } catch (e) {
                board = List.generate(6, (_) => List.filled(7, ''));
              }
            }
          } else {
            board = List.generate(6, (_) => List.filled(7, ''));
          }

          final winner = data['winner'] as String?;

          if (state == 'waiting' || state == 'lobby') {
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              await _loadPlayerData();
            });
            return _buildWaitingLobby(players);
          } else if (state == 'ended' && !_animationController.isAnimating) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    winner == 'draw' ? Icons.handshake : Icons.emoji_events,
                    size: 80,
                    color: winner == 'draw' ? Colors.blue : Colors.amber,
                  ),
                  SizedBox(height: screenHeight * 0.025),
                  Text(
                    winner == 'draw' ? 'Game Ended in Draw!' : '${playerNames[winner] ?? 'Unknown'} Wins!',
                    style: const TextStyle(fontSize: 24, color: Colors.white, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: screenHeight * 0.025),
                  ElevatedButton(
                    onPressed: _exitGame,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.indigo.shade600,
                      padding: EdgeInsets.symmetric(horizontal: screenWidth * 0.075, vertical: screenHeight * 0.02),
                    ),
                    child: const Text('Return to Games', style: TextStyle(fontSize: 16)),
                  ),
                ],
              ),
            );
          } else {
            return Column(
              children: [
                // Player info at top
                _buildPlayerInfo(players, currentPlayer, scores),

                SizedBox(height: screenHeight * 0.025),

                // Game board taking most space
                Expanded(
                  child: Center(
                    child: Container(
                      width: screenWidth * 0.9,
                      height: min(screenHeight * 0.5, screenWidth * 0.8),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Colors.blue.shade300, Colors.blue.shade500],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.blue.shade800.withOpacity(0.3),
                            blurRadius: 10,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: Stack(
                        children: [
                          GridView.builder(
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 7,
                              childAspectRatio: 1.0,
                            ),
                            itemCount: 42,
                            itemBuilder: (context, index) {
                              int row = index ~/ 7;
                              int col = index % 7;
                              return _buildCell(row, col, board, currentPlayer, state);
                            },
                          ),
                          _buildWinningLine(),
                        ],
                      ),
                    ),
                  ),
                ),

                // Current player info at bottom
                Container(
                  padding: EdgeInsets.all(screenWidth * 0.04),
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: screenWidth * 0.06, vertical: screenHeight * 0.015),
                    decoration: BoxDecoration(
                      color: Colors.indigo.shade600,
                      borderRadius: BorderRadius.circular(25),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.play_arrow,
                          color: Colors.white,
                        ),
                        SizedBox(width: screenWidth * 0.02),
                        Text(
                          currentPlayer == uid
                              ? 'Your Turn - Place your piece!'
                              : '${playerNames[currentPlayer] ?? 'Opponent'}\'s Turn',
                          style: const TextStyle(
                            fontSize: 16,
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          }
        },
      ),
    );
  }
}

class WinningLinePainter extends CustomPainter {
  final List<Offset> winningLine;
  final double animationValue;

  WinningLinePainter({required this.winningLine, required this.animationValue});

  @override
  void paint(Canvas canvas, Size size) {
    if (winningLine.length != 4) return;

    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = 8.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // Calculate cell dimensions
    final cellWidth = size.width / 7;
    final cellHeight = size.height / 6;

    // Convert grid positions to pixel positions (center of each cell)
    final pixelPositions = winningLine.map((offset) {
      return Offset(
        offset.dx * cellWidth + cellWidth / 2,
        offset.dy * cellHeight + cellHeight / 2,
      );
    }).toList();

    // Draw animated line connecting the four winning positions
    if (animationValue > 0) {
      final path = Path();
      path.moveTo(pixelPositions[0].dx, pixelPositions[0].dy);

      // Calculate how many segments to draw based on animation progress
      final totalSegments = 3.0; // Three segments between four points
      final animatedSegments = totalSegments * animationValue;

      if (animatedSegments >= 1.0) {
        path.lineTo(pixelPositions[1].dx, pixelPositions[1].dy);
      }
      if (animatedSegments >= 2.0) {
        path.lineTo(pixelPositions[2].dx, pixelPositions[2].dy);
      }
      if (animatedSegments >= 3.0) {
        path.lineTo(pixelPositions[3].dx, pixelPositions[3].dy);
      }

      canvas.drawPath(path, paint);

      // Draw glowing effect at the end of the line
      if (animationValue < 1.0) {
        final currentPointIndex = animatedSegments.floor();
        final segmentProgress = animatedSegments - currentPointIndex;

        if (currentPointIndex < 3) {
          final startPoint = pixelPositions[currentPointIndex];
          final endPoint = pixelPositions[currentPointIndex + 1];
          final currentPoint = Offset(
            startPoint.dx + (endPoint.dx - startPoint.dx) * segmentProgress,
            startPoint.dy + (endPoint.dy - startPoint.dy) * segmentProgress,
          );

          final glowPaint = Paint()
            ..color = Colors.white.withOpacity(0.8)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10.0);

          canvas.drawCircle(currentPoint, 12.0, glowPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant WinningLinePainter oldDelegate) {
    return oldDelegate.animationValue != animationValue ||
        oldDelegate.winningLine != winningLine;
  }
}

class SuperDashGame extends StatefulWidget {
  const SuperDashGame({super.key});

  @override
  State<SuperDashGame> createState() => _SuperDashGameState();
}

class _SuperDashGameState extends State<SuperDashGame> with TickerProviderStateMixin {
  // Game constants
  static const double playerWidth = 50.0;
  static const double playerHeight = 50.0;
  static const double obstacleWidth = 30.0;
  static const double obstacleHeight = 50.0;
  static const double groundHeight = 80.0; // Increased for better visibility
  static const double gravity = 0.8; // Reduced for smoother jump
  static const double jumpVelocity = -18.0;
  static const double baseGameSpeed = 3.0;
  static const double speedIncreasePerSecond = 0.02;

  // Game state
  late AnimationController _controller;
  late double playerY;
  late double playerVelocity;
  late double gameTime;
  late double currentSpeed;
  late List<Obstacle> obstacles;
  late int score;
  late bool isGameOver;
  late bool isJumping;
  late bool isStarted;
  late bool showStartScreen;

  // Audio Players (optional - add audioplayers dependency if needed)
  final AudioPlayer _jumpSoundPlayer = AudioPlayer();
  final AudioPlayer _coinSoundPlayer = AudioPlayer();
  final AudioPlayer _gameOverSoundPlayer = AudioPlayer();
  final AudioPlayer _backgroundMusicPlayer = AudioPlayer();

  @override
  void initState() {
    super.initState();
    _initializeGame();
    _initializeSounds();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(minutes: 10), // Long duration for continuous animation
    )..addListener(_updateGame);
    showStartScreen = true;
  }

  void _initializeGame() {
    playerY = 0;
    playerVelocity = 0;
    gameTime = 0;
    currentSpeed = baseGameSpeed;
    obstacles = [];
    score = 0;
    isGameOver = false;
    isJumping = false;
    isStarted = false;
  }

  Future<void> _initializeSounds() async {
    try {
      // Preload sounds (add audioplayers to pubspec.yaml)
      await _jumpSoundPlayer.setSource(AssetSource('sounds/jump.wav'));
      await _coinSoundPlayer.setSource(AssetSource('sounds/coin.wav'));
      await _gameOverSoundPlayer.setSource(AssetSource('sounds/game_over.wav'));

      // Set volume levels
      await _jumpSoundPlayer.setVolume(0.7);
      await _coinSoundPlayer.setVolume(0.8);
      await _gameOverSoundPlayer.setVolume(0.8);

      // Optional: Background music
      // await _backgroundMusicPlayer.setSource(AssetSource('sounds/background_music.mp3'));
      // await _backgroundMusicPlayer.setVolume(0.3);
      // await _backgroundMusicPlayer.setReleaseMode(ReleaseMode.loop);
    } catch (e) {
      print('Error loading sounds: $e');
    }
  }

  void _updateGame() {
    if (isGameOver || !isStarted) return;

    setState(() {
      // Update player physics
      playerVelocity += gravity;
      playerY += playerVelocity;

      // Keep player on ground
      if (playerY > 0) {
        playerY = 0;
        playerVelocity = 0;
        isJumping = false;
      }

      // Update game time and speed
      gameTime += 1 / 60; // Assuming 60 FPS
      currentSpeed = baseGameSpeed + (speedIncreasePerSecond * gameTime);

      // Generate obstacles (every 1.5 seconds)
      if (gameTime % 1.5 < (1 / 60)) {
        obstacles.add(Obstacle(
          x: MediaQuery.of(context).size.width,
          y: 0,
          width: obstacleWidth,
          height: obstacleHeight + Random().nextDouble() * 20, // Random height variation
        ));
      }

      // Update obstacles
      for (int i = obstacles.length - 1; i >= 0; i--) {
        obstacles[i].x -= currentSpeed;

        // Remove obstacles that are off screen and increment score
        if (obstacles[i].x < -obstacleWidth) {
          obstacles.removeAt(i);
          score += 1;

          // Play coin sound for every 5 points
          if (score % 5 == 0) {
            _playCoinSound();
          }
        }

        // Check collision
        if (_checkCollision(obstacles[i])) {
          isGameOver = true;
          _controller.stop();
          _playGameOverSound();
          _stopBackgroundMusic();
          _handleGameOver();
          break;
        }
      }
    });
  }

  bool _checkCollision(Obstacle obstacle) {
    final screenHeight = MediaQuery.of(context).size.height;
    final playerRect = Rect.fromLTWH(
      MediaQuery.of(context).size.width * 0.2 - playerWidth / 2,
      screenHeight - groundHeight - playerHeight - playerY,
      playerWidth,
      playerHeight,
    );

    final obstacleRect = Rect.fromLTWH(
      obstacle.x,
      screenHeight - groundHeight - obstacle.height,
      obstacle.width,
      obstacle.height,
    );

    return playerRect.overlaps(obstacleRect);
  }

  void _jump() {
    if (!isJumping && !isGameOver && isStarted) {
      setState(() {
        playerVelocity = jumpVelocity;
        isJumping = true;
      });
      _playJumpSound();
    }
  }

  // Sound Methods
  void _playJumpSound() {
    try {
      _jumpSoundPlayer.seek(Duration.zero);
      _jumpSoundPlayer.resume();
    } catch (e) {
      print('Error playing jump sound: $e');
    }
  }

  void _playCoinSound() {
    try {
      _coinSoundPlayer.seek(Duration.zero);
      _coinSoundPlayer.resume();
    } catch (e) {
      print('Error playing coin sound: $e');
    }
  }

  void _playGameOverSound() {
    try {
      _gameOverSoundPlayer.seek(Duration.zero);
      _gameOverSoundPlayer.resume();
    } catch (e) {
      print('Error playing game over sound: $e');
    }
  }

  void _playBackgroundMusic() {
    try {
      // Uncomment if you have background music
      // _backgroundMusicPlayer.resume();
    } catch (e) {
      print('Error playing background music: $e');
    }
  }

  void _stopBackgroundMusic() {
    try {
      // _backgroundMusicPlayer.pause();
    } catch (e) {
      print('Error stopping background music: $e');
    }
  }

  void _handleGameOver() {
    if (score >= 20) {
      _awardCoins();
    } else {
      _showGameOverDialog(
        'Game Over!\nScore: $score\nScore 20+ points to earn 100 coins!',
        showContinue: true,
      );
    }
  }

  Future<void> _awardCoins() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        final userDoc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
        final currentCoins = userDoc['coins'] ?? 0;
        final currentMaxCoinsEver = userDoc['maxCoinsEver'] ?? currentCoins;
        final coinsEarned = 100;

        await saveUserData(currentCoins + coinsEarned, (currentMaxCoinsEver + coinsEarned) ~/ 100,
            maxCoinsEver: currentMaxCoinsEver + coinsEarned);
        await saveTransaction('Super Dash', coinsEarned, DateTime.now(), 'earned');

        if (mounted) {
          _showGameOverDialog('Game Over!\nScore: $score\nYou earned $coinsEarned coins!', showContinue: false);
        }
      } catch (e) {
        print('Error awarding coins: $e');
        if (mounted) {
          _showGameOverDialog('Game Over!\nScore: $score\nError awarding coins.', showContinue: false);
        }
      }
    }
  }

  void _showGameOverDialog(String message, {bool showContinue = true}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Game Over'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _exitGame();
            },
            child: const Text('Exit'),
          ),
          if (showContinue)
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                _restartGame();
              },
              child: const Text('Play Again'),
            ),
        ],
      ),
    );
  }

  void _restartGame() {
    setState(() {
      _initializeGame();
    });
    _controller.repeat(); // Restart animation
    _playBackgroundMusic();
  }

  void _startGame() {
    if (!isStarted && !isGameOver) {
      setState(() {
        isStarted = true;
        showStartScreen = false;
      });
      _controller.repeat(); // Continuous animation
      _playBackgroundMusic();
    }
  }

  Future<void> _exitGame() async {
    _controller.stop();
    _stopBackgroundMusic();
    await _disposeSounds();
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const GamesSelectionPage()),
          (route) => false,
    );
  }

  Future<void> _disposeSounds() async {
    try {
      await _jumpSoundPlayer.dispose();
      await _coinSoundPlayer.dispose();
      await _gameOverSoundPlayer.dispose();
      await _backgroundMusicPlayer.dispose();
    } catch (e) {
      print('Error disposing sounds: $e');
    }
  }

  Future<void> _showExitConfirmation() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Exit Game?'),
        content: const Text('Are you sure you want to exit? Your progress will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Exit'),
          ),
        ],
      ),
    );

    if (result == true) {
      _exitGame();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _disposeSounds();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final safeArea = MediaQuery.of(context).padding;

    return Scaffold(
      backgroundColor: Colors.blueGrey.shade50,
      body: SafeArea(
        child: GestureDetector(
          onTap: showStartScreen ? _startGame : _jump,
          child: Stack(
            children: [
              // Animated Sky Background with Gradient
              AnimatedContainer(
                duration: const Duration(milliseconds: 500),
                width: double.infinity,
                height: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isGameOver
                        ? [Colors.grey.shade300, Colors.grey.shade500]
                        : [
                      Colors.blue.shade200,
                      Colors.lightBlue.shade100,
                      Colors.cyan.shade50.withOpacity(0.8),
                    ],
                  ),
                ),
              ),

              // Animated Clouds
              ...List.generate(3, (index) => _buildAnimatedCloud(screenWidth, screenHeight, index)),

              // Ground with Grass Texture
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  height: groundHeight,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Colors.green.shade600, Colors.green.shade800],
                    ),
                    border: Border.all(color: Colors.green.shade900, width: 2),
                  ),
                  child: CustomPaint(
                    painter: GrassPainter(),
                    size: Size.infinite,
                  ),
                ),
              ),

              // Player (Animated Character)
              if (!showStartScreen)
                Positioned(
                  left: screenWidth * 0.2 - playerWidth / 2,
                  bottom: groundHeight + playerY,
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, child) {
                      return Transform.translate(
                        offset: Offset(0, sin(gameTime * 10) * 2), // Bouncing idle animation
                        child: Container(
                          width: playerWidth,
                          height: playerHeight,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Colors.red.shade400, Colors.red.shade600],
                            ),
                            borderRadius: BorderRadius.circular(25),
                            border: Border.all(color: Colors.red.shade800, width: 3),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.4),
                                blurRadius: 8,
                                offset: const Offset(4, 4),
                              ),
                            ],
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              // Character body
                              Icon(
                                Icons.run_circle,
                                color: Colors.white,
                                size: 35,
                              ),
                              // Jump particles
                              if (isJumping)
                                ...List.generate(3, (i) => Positioned(
                                  top: -10 - i * 5,
                                  left: i * 5.0,
                                  child: Icon(
                                    Icons.circle,
                                    size: 6,
                                    color: Colors.yellow.shade300.withOpacity(0.8 - i * 0.2),
                                  ),
                                )),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),

              // Obstacles with Variation
              if (!showStartScreen)
                ...obstacles.map((obstacle) => AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) {
                    return Positioned(
                      left: obstacle.x,
                      bottom: groundHeight,
                      child: Container(
                        width: obstacle.width,
                        height: obstacle.height,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Colors.brown.shade500, Colors.brown.shade700],
                          ),
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(8),
                            topRight: Radius.circular(8),
                          ),
                          border: Border.all(color: Colors.brown.shade900, width: 2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.3),
                              blurRadius: 4,
                              offset: const Offset(2, 2),
                            ),
                          ],
                        ),
                        child: CustomPaint(
                          painter: SpikePainter(),
                          size: Size(obstacle.width, obstacle.height),
                        ),
                      ),
                    );
                  },
                )).toList(),

              // Score Display with Animation
              if (!showStartScreen)
                Positioned(
                  top: safeArea.top + 20,
                  left: 20,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.deepPurple.shade700, Colors.deepPurple.shade900],
                      ),
                      borderRadius: BorderRadius.circular(25),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.deepPurple.withOpacity(0.5),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        const Text(
                          'Score',
                          style: TextStyle(
                            fontSize: 14,
                            color: Colors.white70,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '$score',
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            color: Colors.amber,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // Reward Badge
              if (!showStartScreen && score >= 15)
                Positioned(
                  top: safeArea.top + 20,
                  right: 20,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.amber.shade400, Colors.amber.shade600],
                      ),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.amber.shade300,
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star, color: Colors.white, size: 16),
                        const SizedBox(width: 4),
                        const Text(
                          '100 Coins!',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // Start Screen
              if (showStartScreen)
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Game Title with Animation
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 1000),
                        child: const Text(
                          'Super Dash',
                          style: TextStyle(
                            fontSize: 48,
                            fontWeight: FontWeight.w900,
                            color: Colors.deepPurple,
                            shadows: [
                              Shadow(
                                color: Colors.deepPurple,
                                offset: Offset(0, 4),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(height: screenHeight * 0.05),
                      // Start Button
                      GestureDetector(
                        onTap: _startGame,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 20),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Colors.deepPurple.shade600, Colors.deepPurple.shade800],
                            ),
                            borderRadius: BorderRadius.circular(30),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.deepPurple.withOpacity(0.4),
                                blurRadius: 12,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: const Text(
                            'START DASH!',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                              letterSpacing: 2,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: screenHeight * 0.05),
                      // Instructions
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: screenWidth * 0.1),
                        child: Column(
                          children: [
                            Text(
                              'Tap anywhere to jump!',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Colors.deepPurple.shade700,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            SizedBox(height: screenHeight * 0.02),
                            Text(
                              'Avoid obstacles and run as far as you can!',
                              style: TextStyle(
                                fontSize: 16,
                                color: Colors.deepPurple.shade600,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            SizedBox(height: screenHeight * 0.03),
                            Container(
                              padding: EdgeInsets.all(screenWidth * 0.04),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [Colors.amber.shade300, Colors.amber.shade500],
                                ),
                                borderRadius: BorderRadius.circular(15),
                                border: Border.all(color: Colors.amber.shade600),
                              ),
                              child: RichText(
                                textAlign: TextAlign.center,
                                text: TextSpan(
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                  children: [
                                    const WidgetSpan(
                                      child: Icon(Icons.star, color: Colors.orange, size: 20),
                                    ),
                                    const TextSpan(text: ' '),
                                    TextSpan(
                                      text: '20+ Points = 100 Coins!',
                                      style: TextStyle(color: Colors.black),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

              // Game Over Overlay
              if (isGameOver)
                Center(
                  child: Container(
                    padding: EdgeInsets.all(screenWidth * 0.1),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.8),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.close,
                          size: 80,
                          color: Colors.red,
                        ),
                        SizedBox(height: screenHeight * 0.02),
                        Text(
                          'Game Over!',
                          style: TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(height: screenHeight * 0.01),
                        Text(
                          'Final Score: $score',
                          style: TextStyle(
                            fontSize: 24,
                            color: Colors.white70,
                          ),
                        ),
                        SizedBox(height: screenHeight * 0.03),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            ElevatedButton.icon(
                              onPressed: () {
                                _restartGame();
                              },
                              icon: const Icon(Icons.refresh),
                              label: const Text('Play Again'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.green.shade600,
                                padding: EdgeInsets.symmetric(horizontal: screenWidth * 0.05, vertical: screenHeight * 0.015),
                              ),
                            ),
                            ElevatedButton.icon(
                              onPressed: _showExitConfirmation,
                              icon: const Icon(Icons.exit_to_app),
                              label: const Text('Exit'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.red.shade600,
                                padding: EdgeInsets.symmetric(horizontal: screenWidth * 0.05, vertical: screenHeight * 0.015),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAnimatedCloud(double screenWidth, double screenHeight, int index) {
    final cloudX = (gameTime * 20 + index * 100) % (screenWidth + 100) - 50;
    return Positioned(
      left: cloudX,
      top: screenHeight * (0.1 + index * 0.1),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 2000),
        width: 80 + index * 20,
        height: 40 + index * 10,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.9),
          borderRadius: BorderRadius.circular(40),
          boxShadow: [
            BoxShadow(
              color: Colors.white.withOpacity(0.6),
              blurRadius: 15,
              spreadRadius: 3,
            ),
          ],
        ),
      ),
    );
  }
}

// Custom Painter for Grass Texture
class GrassPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.green.shade700;
    final grassPaint = Paint()
      ..color = Colors.green.shade400
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.0;

    // Draw base grass
    canvas.drawRect(Offset.zero & size, paint);

    // Draw grass blades
    final random = Random();
    for (int i = 0; i < size.width / 10; i++) {
      final x = i * 10.0 + random.nextDouble() * 5;
      final height = 5 + random.nextDouble() * 10;
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x, size.height - height),
        grassPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// Custom Painter for Spikes on Obstacles
class SpikePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    final paint = Paint()
      ..color = Colors.brown.shade900
      ..style = PaintingStyle.fill;

    path.moveTo(0, size.height);
    path.lineTo(size.width / 2, size.height - 10);
    path.lineTo(size.width, size.height);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// Obstacle Class
class Obstacle {
  double x;
  double y;
  double width;
  double height;

  Obstacle({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });
}

// --- END OF APP CODE ---