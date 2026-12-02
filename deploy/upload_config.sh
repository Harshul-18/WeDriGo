#!/bin/sh
# Uploads the app's settings to the Worker's KV store. Run from deploy/:
#   ./upload_config.sh
# Edit ../assets/*.csv (or point the --path flags at the organisers' files) first.
# The weather endpoint is read from ../lib/weather.dart unless WEATHER_ENDPOINT is set.
set -e
cd "$(dirname "$0")"
ENDPOINT="${WEATHER_ENDPOINT:-$(grep -A1 'defaultWeatherEndpoint =' ../lib/weather.dart | grep -o "https://[^']*")}"
if [ -z "$ENDPOINT" ]; then echo "Set WEATHER_ENDPOINT=https://..." >&2; exit 1; fi
npx wrangler kv key put thresholds.csv --path ../assets/thresholds.csv --binding CONFIG --remote
npx wrangler kv key put sites.csv --path ../assets/sites.csv --binding CONFIG --remote
npx wrangler kv key put task_settings.csv --path ../assets/task_settings.csv --binding CONFIG --remote
npx wrangler kv key put weather_endpoint "$ENDPOINT" --binding CONFIG --remote
echo "Uploaded. Phones pick up the change within 5 minutes, at their next start."
