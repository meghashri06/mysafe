<div align="center">

![MySafe · Flutter](readme-assets/banner.svg)

![Flutter](https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&logo=flutter&logoColor=white) ![Dart](https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&logo=dart&logoColor=white) ![SQLite](https://img.shields.io/badge/SQLite-003B57?style=for-the-badge&logo=sqlite&logoColor=white)

</div>

A safety app built with Flutter. **Tap SOS, and send your location to your emergency contacts by SMS or WhatsApp.**

## 📸 App preview

**Home, SOS alert and fake call**

![Home, SOS alert and fake call](readme-assets/mysafe-preview.jpg)

## 🆘 How SOS works
```mermaid
flowchart LR
A([🆘 Tap SOS]) --> B[📍 Get location] --> C[📇 Contact list] --> D([💬 SMS or WhatsApp])
```

1. Save your emergency contacts.
2. Tap **SOS**.
3. The app gets your location and writes an emergency message with a Google Maps link.
4. Each contact is listed with **Send SMS** and **Send WhatsApp** buttons. Tap to open the message, then send it.

## ⭐ Features
- One-tap SOS with location
- Add and delete emergency contacts
- Profile with address and medical information
- Fake police call with audio, to help leave an unsafe situation
- Contacts and profile stored on the phone (SQLite)

## 🧰 Built with
Flutter, Dart, Riverpod, sqflite, geolocator, url_launcher, just_audio

## ▶️ Run it
This repository holds the main source file and `pubspec.yaml`.
1. `flutter create mysafe`
2. Copy `pubspec.yaml` into the project and `main.dart` into `lib/`
3. Add `assets/audio/police_call.mp3` and `assets/images/logo.png`
4. `flutter pub get && flutter run`

---
Built by [Meghashri Chandrasekaran](https://github.com/meghashri06)
