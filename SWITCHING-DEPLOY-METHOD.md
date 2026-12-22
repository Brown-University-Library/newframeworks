# Switching back to a direct GitHub Actions deploy

**Now:** GitHub Actions builds the site into the `deploy` branch, and a cron job on Reclaim pulls it. See [DEPLOYING.md](DEPLOYING.md).

**After this guide:** GitHub Actions copies the site straight to Reclaim over SSH, and the cron job is off.

Only do this if Reclaim confirms that GitHub's servers can reach the account over SSH. The current method works without that, so switching is optional.

| | Server pulls (now) | Direct deploy |
|---|---|---|
| Works if the host blocks GitHub | Yes | No |
| Time to go live after the build | Up to 5 minutes | Seconds |
| A failed copy shows in the Actions tab | No, only in the server log | Yes |
| Server login stored in GitHub | None | A deploy key |

You need admin access to this repo, the `gh` command-line tool, and SSH access to the Reclaim account. Replace `USER` and `HOST` with the account's login, and run everything from the root of the repo on an up-to-date `master`.

- [1. Check that GitHub can connect](#1-check-that-github-can-connect)
- [2. Back up the live site](#2-back-up-the-live-site)
- [3. Set up a deploy key](#3-set-up-a-deploy-key)
- [4. Switch the workflow, as a dry run](#4-switch-the-workflow-as-a-dry-run)
- [5. Turn off the cron job and go live](#5-turn-off-the-cron-job-and-go-live)
- [6. Clean up later](#6-clean-up-later)
- [Go back to server pulls](#go-back-to-server-pulls)
- [About the original SFTP action](#about-the-original-sftp-action)

## 1. Check that GitHub can connect

This changes nothing on the live site. It brings back the test used in December 2026, which tries SSH from six GitHub servers.

```bash
git checkout e7f8bd9 -- .github/workflows/ssh-diagnose.yml .github/scripts/ssh-probe.sh
git commit -m "ci: restore SSH diagnostics [skip ci]"
git push origin master
printf '%s' 'HOST' | gh secret set FTP_SERVER
gh workflow run ssh-diagnose.yml
```

Open the run in the [Actions tab](https://github.com/Brown-University-Library/newframeworks/actions) and read the end of the **Probe Reclaim SSH** step in **each of the six jobs**. A green check only means the test ran, not that it connected.

- **All six say `HANDSHAKE OK`:** continue.
- **Any say `TCP TIMEOUT`, `CLOSED AT BANNER`, or `REFUSED`:** stop. GitHub is still blocked, at least some of the time, so direct deploys would fail at random. Keep the current method.

Run it again on another day before you continue, because blocks can come and go. Don't run it repeatedly, since that can trigger a block.

Then remove the test:

```bash
git rm .github/workflows/ssh-diagnose.yml .github/scripts/ssh-probe.sh
git commit -m "ci: remove SSH diagnostics [skip ci]"
git push origin master
gh secret delete FTP_SERVER
```

## 2. Back up the live site

```bash
ssh USER@HOST 'tar czf ~/public_html-backup-$(date +%F).tar.gz -C ~ public_html && ls -lh ~/public_html-backup-*.tar.gz'
```

## 3. Set up a deploy key

Use a new key that does only this job, not your own key or the account password.

1. Create the key and authorize it on the server:

   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/reclaim_deploy -N "" -C "gha-deploy-newframeworks"
   ssh-copy-id -i ~/.ssh/reclaim_deploy.pub USER@HOST
   ```

2. Check that it works. This should print `KEY_OK` and a path to `rsync`:

   ```bash
   ssh -i ~/.ssh/reclaim_deploy -o IdentitiesOnly=yes -o BatchMode=yes USER@HOST 'echo KEY_OK; command -v rsync'
   ```

3. Save the server's host keys, then compare the two lists of fingerprints. Every line in the first list must also be in the second:

   ```bash
   ssh-keyscan HOST 2>/dev/null > /tmp/reclaim_known_hosts
   ssh-keygen -lf /tmp/reclaim_known_hosts
   ssh USER@HOST 'for f in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$f"; done'
   ```

4. **Limit who can use the key.** In GitHub, go to **Settings → Environments → ghreclaim**. Under **Deployment branches and tags**, choose **Selected branches and tags** and add `master`. Without this, anyone who can push a branch could use the key.

5. Store the login in that environment. Use the same `HOST` as in item 3:

   ```bash
   gh secret set SSH_PRIVATE_KEY --env ghreclaim < ~/.ssh/reclaim_deploy
   gh secret set SSH_KNOWN_HOSTS --env ghreclaim < /tmp/reclaim_known_hosts
   printf '%s' 'HOST' | gh secret set DEPLOY_HOST --env ghreclaim
   printf '%s' 'USER' | gh secret set DEPLOY_USER --env ghreclaim
   ```

## 4. Switch the workflow, as a dry run

From this push until step 5 is done, pushes to `master` don't update the live site.

1. Replace everything in `.github/workflows/hugo.yml` with this:

   ```yaml
   name: deploy to reclaim
   on:
     push:
       branches: [ master ]

   permissions:
     contents: read

   concurrency: deploy-reclaim

   jobs:
     deploy:
       if: github.repository_id == '707771755'
       runs-on: ubuntu-latest
       environment: ghreclaim
       steps:
         - name: Checkout
           uses: actions/checkout@v7.0.1
           with:
             submodules: true  # Fetch Hugo themes (true OR recursive)
             fetch-depth: 0    # Fetch all history for .GitInfo and .Lastmod

         - name: Setup Hugo
           uses: peaceiris/actions-hugo@v3.3.0
           with:
             hugo-version: 'latest'
             dart-sass-version: '1.108.2'
             extended: true

         - name: Build
           run: hugo -e production --minify

         - name: List output files
           run: ls public

         - name: Configure SSH
           env:
             SSH_PRIVATE_KEY: ${{ secrets.SSH_PRIVATE_KEY }}
             SSH_KNOWN_HOSTS: ${{ secrets.SSH_KNOWN_HOSTS }}
           run: |
             install -m 700 -d ~/.ssh
             (umask 077; printf '%s\n' "$SSH_PRIVATE_KEY" > ~/.ssh/deploy_key)
             printf '%s\n' "$SSH_KNOWN_HOSTS" > ~/.ssh/known_hosts

         - name: Deploy (rsync over SSH)
           env:
             DEPLOY_HOST: ${{ secrets.DEPLOY_HOST }}
             DEPLOY_USER: ${{ secrets.DEPLOY_USER }}
           run: |
             # --delete with an empty or broken build would wipe the site.
             test -s public/index.html
             test -d public/docs
             rsync -rlcz --delete --dry-run --itemize-changes \
               --exclude '.well-known/' \
               --exclude 'cgi-bin/' \
               --exclude '.htaccess' \
               -e "ssh -i $HOME/.ssh/deploy_key -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=20" \
               public/ "$DEPLOY_USER@$DEPLOY_HOST:public_html/"
   ```

2. Commit and push:

   ```bash
   git add .github/workflows/hugo.yml
   git commit -m "ci: deploy directly over SSH (dry run)"
   git push origin master
   ```

3. In the Actions tab, open the **Deploy (rsync over SSH)** step. It lists what a real run would change. If nothing else has changed since the last deploy, the list is empty. Lines starting with `*deleting` are files that would be removed, so make sure you recognize every one.

If the step fails or the list looks wrong, [go back to server pulls](#go-back-to-server-pulls). The live site hasn't been touched.

## 5. Turn off the cron job and go live

> **Warning:** once `--dry-run` is gone, every push to `master` deletes files on the live site that aren't in the build, apart from the three excluded paths. The current method does the same.

1. Turn off the cron job. This saves a copy of your cron jobs, removes only the `site-pull.sh` line, and prints what's left:

   ```bash
   ssh USER@HOST 'crontab -l > ~/crontab-before.txt && { grep -v site-pull.sh ~/crontab-before.txt; true; } | crontab - && crontab -l'
   ```

2. In `.github/workflows/hugo.yml`, remove `--dry-run` from the `rsync` line. Commit and push:

   ```bash
   git add .github/workflows/hugo.yml
   git commit -m "ci: enable direct deploy"
   git push origin master
   ```

3. When the run is green, check the home page, an artist page, and the images in a browser.

4. Push a small visible edit and confirm that it goes live.

5. Update **README.md** and **DEPLOYING.md**, which still describe the cron job.

## 6. Clean up later

Wait until direct deploys have worked for a couple of weeks. Until then, these make it easy to go back.

```bash
git push origin --delete deploy
git rm .github/scripts/site-pull.sh
git commit -m "ci: remove server-pull script [skip ci]"
git push origin master
ssh USER@HOST 'rm -rf ~/site-deploy ~/site-pull.sh ~/site-pull.log ~/.site-deploy.last ~/.site-deploy.lock'
```

## Go back to server pulls

This works at any point before step 6.

1. Restore the current workflow and push. This is the version that publishes to the `deploy` branch:

   ```bash
   git checkout fe8fdbc -- .github/workflows/hugo.yml
   git commit -m "ci: go back to server pulls"
   git push origin master
   ```

2. If you turned off the cron job, add it back. Run `crontab -e` on the server, or use **Cron Jobs** in cPanel, and add:

   ```text
   */5 * * * * /bin/bash $HOME/site-pull.sh >> $HOME/site-pull.log 2>&1 || tail -n 5 $HOME/site-pull.log
   ```

3. When the build is green, copy the whole site once, so the live site matches the `deploy` branch:

   ```bash
   ssh USER@HOST 'rm -f ~/.site-deploy.last && bash ~/site-pull.sh >> ~/site-pull.log 2>&1; tail -n 5 ~/site-pull.log'
   ```

4. If you're not going to try again, remove the key. Delete the four secrets from the **ghreclaim** environment, and delete the `gha-deploy-newframeworks` line from `~/.ssh/authorized_keys` on the server.

## About the original SFTP action

Before December 21, 2026, the workflow used `Dylan700/sftp-upload-action` with the account password. **Use the `rsync` workflow above instead of restoring it:**

- It needs the account password stored in GitHub. A deploy key can be removed without changing the password.
- It's set to delete server files that aren't in the build, with no exceptions listed for `.htaccess`, `.well-known/`, or `cgi-bin/`.
- It runs `@latest`, so someone else's update could change what it does with your password.

If you still need it, do steps 1 and 2, and turn off the cron job as in step 5. Then:

1. Set the three secrets it needs. The last command asks for the password:

   ```bash
   printf '%s' 'HOST' | gh secret set FTP_SERVER
   printf '%s' 'USER' | gh secret set FTP_USERNAME
   gh secret set FTP_PASSWORD
   ```

2. Restore the old file:

   ```bash
   git checkout 22a7793 -- .github/workflows/hugo.yml
   ```

3. **Change `port: 21` to `port: 22`.** The last version used 21, which is the FTP port and doesn't work for SFTP.

4. Commit and push. **This deploys to the live site right away. There is no dry run.**
