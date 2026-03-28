const functions = require("firebase-functions");
const admin = require("firebase-admin");
admin.initializeApp();

// Send notification to ADMIN when user sends new support message
exports.notifyAdminNewMessage = functions.firestore
    .document("support_chats/{chatId}")
    .onCreate(async (snap, context) => {
      const data = snap.data();

      // Only notify admin for USER messages (not admin replies)
      if (!data.isUser) {
        return null;
      }

      try {
        // Get all admin users
        const adminUsers = await admin.firestore()
            .collection("users")
            .where("isAdmin", "==", true)
            .get();

        if (adminUsers.empty) {
          console.log("No admin users found");
          return null;
        }

        const promises = [];

        adminUsers.forEach((adminDoc) => {
          const adminData = adminDoc.data();
          const adminToken = adminData.fcmToken;

          if (adminToken) {
            const message = {
              token: adminToken,
              notification: {
                title: "New Support Message",
                body: `New message from ${data.senderName || "User"}: ${data.message.length > 50 ? data.message.substring(0, 50) + "..." : data.message}`,
              },
              data: {
                type: "new_support_message",
                chatId: context.params.chatId,
                userId: data.userId,
              },
            };

            promises.push(admin.messaging().send(message));
          }
        });

        console.log(`Sending notifications to ${promises.length} admins`);
        return Promise.all(promises);
      } catch (error) {
        console.error("Error sending admin notification:", error);
        return null;
      }
    });

// Send notification to ADMIN when user creates reward request
exports.notifyAdminRewardRequest = functions.firestore
    .document("reward_requests/{requestId}")
    .onCreate(async (snap, context) => {
      const data = snap.data();

      try {
        // Get all admin users
        const adminUsers = await admin.firestore()
            .collection("users")
            .where("isAdmin", "==", true)
            .get();

        if (adminUsers.empty) {
          console.log("No admin users found");
          return null;
        }

        const promises = [];

        adminUsers.forEach((adminDoc) => {
          const adminData = adminDoc.data();
          const adminToken = adminData.fcmToken;

          if (adminToken) {
            const message = {
              token: adminToken,
              notification: {
                title: "New Reward Request",
                body: `${data.userName} requested: ${data.rewardName} (₹${data.amount})`,
              },
              data: {
                type: "new_reward_request",
                requestId: context.params.requestId,
                userId: data.userId,
              },
            };

            promises.push(admin.messaging().send(message));
          }
        });

        console.log(`Sending reward notifications to ${promises.length} admins`);
        return Promise.all(promises);
      } catch (error) {
        console.error("Error sending reward notification to admin:", error);
        return null;
      }
    });

// Send notification to USER when admin replies to support chat
exports.notifyUserAdminReply = functions.firestore
    .document("support_chats/{chatId}")
    .onCreate(async (snap, context) => {
      const data = snap.data();

      // Only notify user for ADMIN replies (not user messages)
      if (data.isUser) {
        return null;
      }

      try {
        // Get user's FCM token
        const userDoc = await admin.firestore()
            .collection("users")
            .doc(data.userId)
            .get();

        if (!userDoc.exists) {
          console.log("User not found");
          return null;
        }

        const userData = userDoc.data();
        const token = userData.fcmToken;

        if (!token) {
          console.log("No FCM token for user");
          return null;
        }

        const message = {
          token: token,
          notification: {
            title: "New Reply from Support",
            body: data.message.length > 50 ?
                          data.message.substring(0, 50) + "..." : data.message,
          },
          data: {
            type: "admin_reply",
            chatId: context.params.chatId,
            userId: data.userId,
          },
        };

        console.log("Sending admin reply notification to user");
        return admin.messaging().send(message);
      } catch (error) {
        console.error("Error sending user notification:", error);
        return null;
      }
    });

// Send notification to USER when reward request status changes
exports.notifyUserRewardUpdate = functions.firestore
    .document("reward_requests/{requestId}")
    .onUpdate(async (change, context) => {
      const beforeData = change.before.data();
      const afterData = change.after.data();

      // Only trigger if status changed
      if (beforeData.status === afterData.status) {
        return null;
      }

      try {
        // Get user's FCM token
        const userDoc = await admin.firestore()
            .collection("users")
            .doc(afterData.userId)
            .get();

        if (!userDoc.exists) {
          console.log("User not found");
          return null;
        }

        const userData = userDoc.data();
        const token = userData.fcmToken;

        if (!token) {
          console.log("No FCM token for user");
          return null;
        }

        const message = {
          token: token,
          notification: {
            title: `Reward Request ${afterData.status}`,
            body: `Your ${afterData.rewardName} request has been ${afterData.status}`,
          },
          data: {
            type: "reward_update",
            requestId: context.params.requestId,
            status: afterData.status,
          },
        };

        console.log("Sending reward status notification to user");
        return admin.messaging().send(message);
      } catch (error) {
        console.error("Error sending reward notification:", error);
        return null;
      }
    });
