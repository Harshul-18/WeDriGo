#!/bin/zsh
# Runs the app on the connected phone with the assistant's thinking step on
# Groq (for testing before Gemma is downloaded). Speech stays on the phone.
# Asks for the Groq key without showing it. The key is built into this debug
# app only; do not share the APK.
cd "$(dirname "$0")/.."
key="$GROQ_API_KEY"
if [[ -z "$key" ]]; then
  read -rs "key?Groq API key (hidden): "
  echo
fi
flutter run -d RZCYA138ZVA \
  --dart-define=AI_THINK=groq \
  --dart-define=GROQ_API_KEY="$key"
