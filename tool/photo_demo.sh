#!/bin/zsh
# 1. Runs the Assistant's photo features on Groq on this computer.
# 2. Then starts the app on the phone with the same key (for the screen recording).
# Asks for the Groq key without showing it; it is not saved anywhere.
# Usage: tool/photo_demo.sh damage.jpg sky.jpg booking.jpg after.jpg [device]
cd "$(dirname "$0")/.."
key="$GROQ_API_KEY"
if [[ -z "$key" ]]; then
  read -rs "key?Groq API key (hidden): "
  echo
fi
flutter test test/groq_photo_test.dart --reporter expanded \
  --dart-define=GROQ_API_KEY="$key" \
  --dart-define=DAMAGE="$1" --dart-define=SKY="$2" --dart-define=BOOKING="$3" --dart-define=AFTER="$4"
echo
echo "Starting the app on the phone with the key…"
flutter run -d "${5:-RZCYA138ZVA}" --dart-define=GROQ_API_KEY="$key" 2>&1 |
  grep --line-buffered -E "Gemma |Groq|Built|Error|Exception|Flutter run key"
