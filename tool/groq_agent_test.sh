#!/bin/zsh
# Runs the Assistant tab's thinking step on Groq, on this computer, with
# casual multi-turn chats, plus one spoken sentence for the mic (Whisper).
# Asks for the Groq key without showing it; it is not saved anywhere.
# Optional: pass a photo path, e.g. tool/groq_agent_test.sh ~/Desktop/blade.jpg
cd "$(dirname "$0")/.."
key="$GROQ_API_KEY"
if [[ -z "$key" ]]; then
  read -rs "key?Groq API key (hidden): "
  echo
fi
# A spoken test sentence, 16 kHz mono, made with the Mac's own voice.
audio="$(mktemp -d)/speech.wav"
say -o "$audio" --file-format=WAVE --data-format=LEI16@16000 "Can I do a tower inspection at Leiferde tomorrow?"
flutter test test/groq_agent_test.dart --reporter expanded \
  --dart-define=AI_THINK=groq \
  --dart-define=GROQ_API_KEY="$key" \
  --dart-define=AUDIO="$audio" \
  ${1:+--dart-define=PHOTO=$1}
