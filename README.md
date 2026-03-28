# 🎮 Taskjoy - Gamified Rewards Platform

**Taskjoy** is a cross-platform mobile application built with **Flutter** and **Firebase** that incentivizes user engagement through a "Play-to-Earn" ecosystem. Users gather coins by playing games, watching ads, and completing tasks, then redeem those coins for various rewards.

---

## ✨ Key Features

### 🕹️ Gaming & Earning
- **Super Dash**: A fast-paced arcade game where users earn coins based on their high scores.
- **Connect Four**: A real-time multiplayer board game synced via Firebase Firestore.
- **Watch-and-Earn**: Users get a quick coin boost by watching reward-based advertisements.

### 👤 User Engagement
- **Dynamic Profiles**: Select from custom avatars, track stats (Coins, Level, Max Coins), and manage account settings.
- **Leveling System**: Users level up as they collect more coins, unlocking new milestones.
- **Leaderboard**: Compete with other users globally to reach the top rankings.

### 💳 Rewards & Redemption
- **Redeem Portal**: Convert your virtual coins into value-based reward requests.
- **Transaction Ledger**: Transparently track every coin earned and spent.

### 🛠️ Administrative Control
- **Admin Dashboard**: Specialized interface for managing reward requests and users.
- **Support Chat**: Built-in chat system for users to communicate with administrators.
- **Real-time Notifications**: Powered by Firebase Cloud Functions to keep users updated on their rewards and support status.

---

## 🚀 Tech Stack

- **Framework**: [Flutter](https://flutter.dev/) (Multi-platform: Android, iOS, Web, Windows)
- **Database**: [Cloud Firestore](https://firebase.google.com/products/firestore) (Real-time NoSQL)
- **Authentication**: [Firebase Auth](https://firebase.google.com/products/auth) (Email/Password with Verification)
- **Messaging**: [Cloud Messaging (FCM)](https://firebase.google.com/products/cloud-messaging)
- **Backend Logic**: [Cloud Functions](https://firebase.google.com/products/functions) (Node.js)
- **State Management**: Provider-style with `ChangeNotifier`.

---

## 🛠️ Setup Instructions

### Prerequisites
- [Flutter SDK](https://docs.flutter.dev/get-started/install) installed.
- [Firebase project](https://console.firebase.google.com/) set up and connected.

### 1. Clone the repository
```bash
git clone https://github.com/Shivam-1122/Taskjoy.git
cd Taskjoy
```

### 2. Install dependencies
```bash
flutter pub get
```

### 3. Environment Configuration
Create a `.env` file in the root directory and add the following keys (fill in your Firebase configuration):

```env
# Firebase WEB Config
FIREBASE_WEB_API_KEY=YOUR_KEY
FIREBASE_WEB_APP_ID=YOUR_ID

# Firebase ANDROID Config
FIREBASE_ANDROID_API_KEY=YOUR_KEY
FIREBASE_ANDROID_APP_ID=YOUR_ID

# Firebase IOS Config
FIREBASE_IOS_API_KEY=YOUR_KEY
FIREBASE_IOS_APP_ID=YOUR_ID
FIREBASE_IOS_BUNDLE_ID=YOUR_BUNDLE_ID

# Common Firebase Config
FIREBASE_MESSAGING_SENDER_ID=YOUR_SENDER_ID
FIREBASE_PROJECT_ID=YOUR_PROJECT_ID
FIREBASE_AUTH_DOMAIN=YOUR_AUTH_DOMAIN
FIREBASE_STORAGE_BUCKET=YOUR_STORAGE_BUCKET

# Admin Configuration
ADMIN_EMAILS=admin@example.com,shivam112205@gmail.com
```

### 4. Run the app
```bash
flutter run
```

---

## 🛡️ Security
This project uses the `flutter_dotenv` package to keep all sensitive API keys and configuration local. All secrets are stored in the `.env` file, which is excluded from version control via `.gitignore`.

---

## 👨‍💻 Author
**Shivam-1122**  
*Building gamified experiences.*
