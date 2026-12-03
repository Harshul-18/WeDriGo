#!/bin/zsh
# Runs the live Groq tests: one question, and the plain-words "Why" text.
# Asks for the Groq key without showing it; it is not saved anywhere.
cd "$(dirname "$0")/.."
key="$GROQ_API_KEY"
if [[ -z "$key" ]]; then
  read -rs "key?Groq API key (hidden): "
  echo
fi
flutter test test/groq_live_test.dart --reporter expanded --dart-define=GROQ_API_KEY="$key"
