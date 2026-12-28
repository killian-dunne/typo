# Optional Typo counts

Run `node worker.test.mjs` with Node 24 to test the Worker against an in-memory SQLite database. Run `./build.sh test` from the project root for the Swift checks.

The Worker binds DB to a private Cloudflare D1 database named typo-counts. Apply schema.sql once before deployment. Worker logging is disabled. Read totals in the authenticated D1 console.

```sql
SELECT monday, installs, active, SUM(installs) OVER (ORDER BY monday) AS total_installs
FROM weekly ORDER BY monday DESC;
```

Weeks start Monday at 00:00 UTC. An install means the first report from an installation, including an older installation that enables sharing. Active means spelling was on at least once during the week. Spelling can run in the background without any typing.

No device identifier leaves the Mac. Local preferences prevent duplicate reports. Reinstalling after clearing preferences can count twice. Offline requests can be lost. The public endpoint cannot verify a unique person or prevent fabricated counts.
