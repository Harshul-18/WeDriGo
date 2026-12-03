#!/bin/zsh
# Lists the Groq models your key can use, then tries each likely vision model
# with a tiny image. Prints the ones that can see images.
# Asks for the key without showing it; nothing is saved.
key="$GROQ_API_KEY"
if [[ -z "$key" ]]; then
  read -rs "key?Groq API key (hidden): "
  echo
fi

models=$(curl -s https://api.groq.com/openai/v1/models -H "Authorization: Bearer $key" |
  python3 -c 'import json,sys; print("\n".join(sorted(m["id"] for m in json.load(sys.stdin)["data"])))')
echo "Models for this key:"
echo "$models" | sed 's/^/  /'
echo

# A 16x16 red PNG.
img='iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP4z8BAEmIY1TCqYVTDqIbhqgEAvSQ/wQK0FVkAAAAASUVORK5CYII='
echo "Trying image input:"
for m in $(echo "$models" | grep -iE 'vision|vl|scout|maverick|qwen|gemma|llava|muse|pixtral|kimi|llama-4'); do
  body=$(python3 -c 'import json,sys; print(json.dumps({"model":sys.argv[1],"max_completion_tokens":300,"messages":[{"role":"user","content":[{"type":"text","text":"What colour is this image? One word."},{"type":"image_url","image_url":{"url":"data:image/png;base64,"+sys.argv[2]}}]}]}))' "$m" "$img")
  answer=$(curl -s https://api.groq.com/openai/v1/chat/completions -H "Authorization: Bearer $key" -H 'Content-Type: application/json' -d "$body" |
    python3 -c 'import json,sys; d=json.load(sys.stdin); print("OK: "+(d["choices"][0]["message"].get("content") or "").strip()[:60] if "choices" in d else "no: "+d.get("error",{}).get("message","?")[:90])')
  echo "  $m -> $answer"
done
