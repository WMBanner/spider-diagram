# Reports

Spider Diagram can send opt-in reports (people choose in the app: system info and errors, errors only,
or nothing). They go to the Cloudflare Worker in this folder, which stores them in a D1 database. No IP
addresses are stored; just the country Cloudflare reports.

Deploy (after changing `worker.js`):

    npx wrangler login      # once
    npx wrangler deploy

Read the latest reports:

    npx wrangler d1 execute spider-diagram-reports --remote --command "SELECT at, kind, version, country, data FROM reports ORDER BY id DESC LIMIT 20"

Errors grouped by message:

    npx wrangler d1 execute spider-diagram-reports --remote --command "SELECT json_extract(data,'$.message') AS message, COUNT(*) AS n, COUNT(DISTINCT install) AS computers, MAX(version) AS latest FROM reports WHERE kind='error' GROUP BY message ORDER BY n DESC"
