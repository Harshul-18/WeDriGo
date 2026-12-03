#!/bin/zsh
# Runs the app on the connected phone with the assistant's thinking step on
# Groq (for testing before Gemma is downloaded). Speech stays on the phone.
# Asks for the Groq key without showing it. The key is built into this debug
# app only; do not share the APK.
#
#   tool/run_phone_groq.sh          installs "WeDriGo" (com.example.wedrigo)
#   tool/run_phone_groq.sh next     installs "WeDriGo New" next to it (….next),
#                                   so the app already on the phone is kept
# DEVICE=<id> picks another phone (see `flutter devices`).
cd "$(dirname "$0")/.."
key="$GROQ_API_KEY"
if [[ -z "$key" ]]; then
  read -rs "key?Groq API key (hidden): "
  echo
fi
extra=()
if [[ "$1" == "next" ]]; then
  extra=(--android-project-arg=idSuffix=.next)
fi
flutter run -d "${DEVICE:-RZCYA138ZVA}" "${extra[@]}" \
  --dart-define=GROQ_API_KEY="$key"
