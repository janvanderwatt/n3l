# N3L static site

Self-contained static version of the public N3L Design site for deployment behind Caddy at `n3l.com.au`.

## Contents

- `public/` contains the deployable static site.
- `public/assets/` contains local CSS, JavaScript, images, favicon and the contact illustration.
- `scripts/deploy.ps1` packages `public/`, uploads it through SSH alias `gcc-ebennel-202606a_n3l`, installs it to `/home/www/public`, fixes permissions for Caddy, and reloads Caddy.
- `scripts/deploy.cmd` is a Windows CMD wrapper around `deploy.ps1`.

The current snapshot includes:

- `/`
- `/gallery`
- `/bbq`
- `/art`
- `/contact-us`
- `/trailers`
- `/bbq-trailers` as a compatibility redirect to `/bbq/`
- `/sw.js` as a minimal no-op compatibility service worker

## Deploy

From this repo on Windows:

```cmd
.\scripts\deploy.cmd
```

Or with PowerShell:

```powershell
.\scripts\deploy.ps1
```

Optional overrides:

```powershell
.\scripts\deploy.ps1 -HostAlias gcc-ebennel-202606a_n3l -RemoteRoot /home/www/public -SiteUrl https://n3l.com.au
```

The deploy script replaces the contents of `/home/www/public` with the local `public/` directory. It requires the SSH alias to work and the remote user to have passwordless `sudo`.

## Current live setup

As of July 2026, the live server is configured like this:

- Primary public hosts: `n3l.com.au` and `www.n3l.com.au`
- Legacy aliases still served by Caddy: `n3l.lightcat.org` and `n3l.webhop.org`
- Static site root on server: `/home/www/public`
- Caddy config file: `/etc/caddy/Caddyfile`
- Dynamic DNS provider: Porkbun
- DDNS service: `n3l-porkbun-ddns.service`
- DDNS timer: `n3l-porkbun-ddns.timer`
- DDNS env file: `/etc/n3l-porkbun-ddns.env`
- DDNS record targets: wildcard plus apex (`PORKBUN_RECORD_NAMES=*,@`)
- Repo-managed DDNS assets: `ops/porkbun-ddns-update.sh`, `ops/n3l-porkbun-ddns.service`, `ops/n3l-porkbun-ddns.timer`, `ops/n3l-porkbun-ddns.env.example`

The repo still contains older Linode DDNS helper files under `ops/` for migration history. The current `scripts/bootstrap-server.ps1` path is now Porkbun-based.

## First-time Caddy setup

SSH to the server:

```bash
ssh gcc-ebennel-202606a_n3l
```

Install Caddy if needed. On Debian or Ubuntu, the official package flow is:

```bash
sudo apt update
sudo apt install -y debian-keyring debian-archive-keyring apt-transport-https curl
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | sudo gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | sudo tee /etc/apt/sources.list.d/caddy-stable.list
sudo apt update
sudo apt install -y caddy
```

Create the web root and give Caddy access:

```bash
sudo mkdir -p /home/www/public
sudo chown -R caddy:caddy /home/www
sudo find /home/www -type d -exec chmod 755 {} \;
sudo find /home/www -type f -exec chmod 644 {} \;
```

Edit `/etc/caddy/Caddyfile`:

```caddyfile
n3l.com.au, www.n3l.com.au, n3l.lightcat.org, n3l.webhop.org {
	root * /home/www/public
	encode zstd gzip
	file_server
}
```

Validate and reload:

```bash
sudo caddy validate --config /etc/caddy/Caddyfile
sudo systemctl reload caddy
```

Make sure DNS for `n3l.com.au` and `www.n3l.com.au` points to this server before expecting HTTPS certificates to issue successfully. Caddy will not obtain certificates for names that are not both configured in the Caddyfile and resolving to this host.

## Dynamic DNS

Production now uses Porkbun DNS. Caddy serves the site, while a small systemd timer keeps both the wildcard and apex A records for `n3l.com.au` pointed at the server's current public IPv4 address.

Current live DDNS settings on the server are:

```dotenv
PORKBUN_DOMAIN=n3l.com.au
PORKBUN_RECORD_TYPE=A
PORKBUN_TTL=600
PORKBUN_RECORD_NAMES=*,@
```

Fresh Ubuntu server prerequisites:

- Caddy installed and enabled
- `curl` installed
- `jq` installed
- Ports 80 and 443 reachable from the public internet
- Porkbun authoritative nameservers already delegated for `n3l.com.au`
- Porkbun API key and secret key created and allowed to manage `n3l.com.au`

Fresh server DDNS install checklist:

1. Copy `ops/n3l-porkbun-ddns.env.example` to ignored file `ops/n3l-porkbun-ddns.env` and fill in the real API key and secret.
2. From Windows, run `./scripts/bootstrap-server.ps1` to upload the Porkbun updater, install the systemd units, install `curl` and `jq` if missing, and start the timer.
3. On the server, confirm with `sudo systemctl status n3l-porkbun-ddns.service --no-pager`.
4. Confirm the journal shows `created`, `good`, or `nochg` for both `*` and `n3l.com.au`.

The important operational lesson from this migration is that DNS alone is not enough for HTTPS cutover. A fresh server must have all public hostnames present in `/etc/caddy/Caddyfile` before Caddy can obtain certificates for them. We saw SSL protocol errors until `n3l.com.au` and `www.n3l.com.au` were added to the Caddy site block and Caddy was reloaded.

Operational files for the current Porkbun path live under `ops/`:

- `ops/porkbun-ddns-update.sh`
- `ops/n3l-porkbun-ddns.service`
- `ops/n3l-porkbun-ddns.timer`
- `ops/n3l-porkbun-ddns.env.example`

### Historical Linode notes

The repo still contains the older Linode DDNS assets:

Operational files live under `ops/`:

- `ops/linode-ddns-update.sh`
- `ops/n3l-linode-ddns.service`
- `ops/n3l-linode-ddns.timer`
- `ops/n3l-linode-ddns.env.example`

Those files document the earlier `lightcat.org` setup, not the current production DNS path.

If you do need the old Linode path for reference, the server-side env file was `/etc/n3l-linode-ddns.env`, and the token needed permission to read domains and create or update the relevant `lightcat.org` records.

```bash
sudo install -o root -g root -m 0600 /dev/null /etc/n3l-linode-ddns.env
sudoedit /etc/n3l-linode-ddns.env
```

Then enable and test:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now n3l-linode-ddns.timer
sudo systemctl start n3l-linode-ddns.service
sudo systemctl status n3l-linode-ddns.service --no-pager
```

Successful updater output starts with `created` when the record was missing, `good` when the record changed, or `nochg` when the current public IP already matches the DNS record.

To install or refresh that older Linode DDNS updater from this repo in one step, keep the real token in ignored file `ops/n3l-linode-ddns.env`, then run from Windows:

```powershell
.\scripts\bootstrap-server.ps1
```

Use `-NoStart` to install files without enabling/running the timer.

## Static limitations and follow-up notes

The site is now independent of GoDaddy and `wsimg.com`: pages, CSS, JavaScript, images, favicon, manifest and sitemap are served from this repo.

Remaining intentionally static items:

- The contact page keeps a form skeleton, but it does not send email or save enquiries. Wire it to a mail target, form service or backend before using it for live enquiries.
- The previous GoDaddy messaging widget was removed. A simple replacement could be a `mailto:` button once the destination email address is confirmed, or a tiny backend endpoint if enquiries should be collected server-side.
- `/sw.js` is a no-op compatibility service worker, not an offline/PWA implementation.

