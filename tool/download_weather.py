"""Download the organisers' weather API data to a wide CSV (one row per site and 10-minute step).

The API has no forecast runs or lead times: it serves one continuous simulated series.
Requests are split into windows of at most 5 days, the longest horizon the app uses.

    python3 tool/download_weather.py 2025-12-04 2025-12-31 data/weather.csv
"""
import csv
import datetime as dt
import json
import sys
import urllib.request

URL = ("https://fnsbxsrvsdsdojwe01-g3d8a4ajdmg4dtaw.westeurope-01.azurewebsites.net"
       "/api/timeseries/simulation/json")
SITES = {"osnabrueck": (52.27, 8.444), "site_b": (52.50, 9.00)}
MAX_WINDOW = dt.timedelta(days=5)
STEP = dt.timedelta(minutes=10)


def ms(t):
    return int(t.timestamp() * 1000)


def fetch(start, end):
    body = {
        "from": ms(start),
        "to": ms(end),
        "coordinates": [{"lat": la, "lon": lo} for la, lo in SITES.values()],
        "variables": [],  # empty list = every variable the API has
    }
    req = urllib.request.Request(URL, json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=180) as r:
        return json.load(r)["data"]


def main(first_day, last_day, out_path):
    start = dt.datetime.fromisoformat(first_day).replace(tzinfo=dt.timezone.utc)
    stop = dt.datetime.fromisoformat(last_day).replace(tzinfo=dt.timezone.utc) + dt.timedelta(days=1) - STEP
    rows, names = {}, []
    t = start
    while t <= stop:
        end = min(t + MAX_WINDOW - STEP, stop)
        for site_id, site in zip(SITES, fetch(t, end)):
            near = site["nearestCoordinate"]
            for var in site["variables"]:
                if var["name"] not in names:
                    names.append(var["name"])
                for p in var["series"]:
                    row = rows.setdefault((site_id, p["date"]), {
                        "site": site_id, "time_utc": p["date"],
                        "grid_lat": near["lat"], "grid_lon": near["lon"],
                    })
                    row[var["name"]] = p["value"]
        print(f"{t:%Y-%m-%d %H:%M} .. {end:%Y-%m-%d %H:%M} UTC ok", file=sys.stderr)
        t = end + STEP
    with open(out_path, "w", newline="") as f:
        w = csv.DictWriter(f, ["site", "time_utc", "grid_lat", "grid_lon", *names])
        w.writeheader()
        for key in sorted(rows):
            w.writerow(rows[key])
    print(f"{len(rows)} rows, {len(names)} variables -> {out_path}", file=sys.stderr)


if __name__ == "__main__":
    main(*sys.argv[1:4])
