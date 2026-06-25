# N3L static site

Self-contained static version of the public N3L Design site for deployment behind Caddy at `n3l.lightcat.org`.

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
.\scripts\deploy.ps1 -HostAlias gcc-ebennel-202606a_n3l -RemoteRoot /home/www/public -SiteUrl https://n3l.lightcat.org
```

The deploy script replaces the contents of `/home/www/public` with the local `public/` directory. It requires the SSH alias to work and the remote user to have passwordless `sudo`.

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
n3l.lightcat.org {
	root * /home/www/public
	encode zstd gzip
	file_server
}
```

During migration you can also include the old hostname as an alias:

```caddyfile
n3l.lightcat.org, n3l.webhop.org {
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

Make sure DNS for `n3l.lightcat.org` points to this server before expecting HTTPS certificates to issue successfully.

## Dynamic DNS

`n3l.lightcat.org` is managed in Linode DNS. Caddy serves the site, while a small systemd timer keeps the `n3l` A record pointed at the server's current public IPv4 address.

Operational files live under `ops/`:

- `ops/linode-ddns-update.sh`
- `ops/n3l-linode-ddns.service`
- `ops/n3l-linode-ddns.timer`
- `ops/n3l-linode-ddns.env.example`

On the server, create `/etc/n3l-linode-ddns.env` from the example and fill in the Linode API token. The token needs permission to read domains and create/update domain records for `lightcat.org`.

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

To install or refresh the DDNS updater from this repo in one step, keep the real token in ignored file `ops/n3l-linode-ddns.env`, then run from Windows:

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

