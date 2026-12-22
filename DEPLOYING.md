# Deploying the site

The live site is <https://newframeworks.digitalscholarship.brown.edu>. **To deploy, push to `master`.** You don't need a server login, and there is nothing to install or run on the server.

- [Deploy a change](#deploy-a-change)
- [What happens after you push](#what-happens-after-you-push)
- [If your change doesn't show up](#if-your-change-doesnt-show-up)
- [Undo a change](#undo-a-change)
- [Things to avoid](#things-to-avoid)
- [For maintainers: the server side](#for-maintainers-the-server-side)

## Deploy a change

1. Get the latest version:

   ```bash
   git switch master
   git pull
   ```

2. Make your edits, then preview them at <http://localhost:1313>:

   ```bash
   hugo server
   ```

3. Commit and push:

   ```bash
   git add content/docs/team/index.md   # the files you changed
   git commit -m "Describe the change"
   git push origin master
   ```

4. Wait for the build in the [Actions tab](https://github.com/Brown-University-Library/newframeworks/actions) to turn green. It takes about a minute.

5. The change is live within about 5 minutes of the build finishing. Refresh the page with **Cmd+Shift+R** (Mac) or **Ctrl+Shift+R** (Windows) to skip the browser's cached copy.

Working on a branch? Pushing it doesn't deploy anything. The change goes live when the branch is merged into `master`.

## What happens after you push

```text
push to master
  -> GitHub Actions builds the site with Hugo
  -> Actions commits the built site to the `deploy` branch
  -> every 5 minutes, a cron job on Reclaim checks the `deploy` branch
  -> if it changed, the job copies the new files to the live site
```

| Part | Where it is |
|---|---|
| Build and publish workflow | `.github/workflows/hugo.yml` |
| Built site | the `deploy` branch |
| Script that copies it to the live site | `.github/scripts/site-pull.sh` (the server runs its own copy) |

The server fetches the site, rather than GitHub sending it, because the host's firewall drops SSH connections from GitHub's servers. If that block is ever lifted, [SWITCHING-DEPLOY-METHOD.md](SWITCHING-DEPLOY-METHOD.md) explains how to go back to a direct deploy.

## If your change doesn't show up

1. **Look at the latest run in the [Actions tab](https://github.com/Brown-University-Library/newframeworks/actions).**
   - **Red:** the build failed, and the live site stays as it was. Open the run to see the error, then fix it and push again.
   - **No run for your commit:** check that you pushed to `master`, and that the commit message doesn't contain `[skip ci]`.
2. **If the run is green, wait 5 minutes** and refresh with **Cmd+Shift+R** or **Ctrl+Shift+R**.
3. **Check the page's front matter.** Hugo leaves out pages with `draft: true` or a `date` in the future.
4. **Still missing?** The copy to the live site probably failed. The Actions tab can't show that, so ask a maintainer to check the server log.

## Undo a change

Revert the commit and push. The previous version goes live the same way as any other change:

```bash
git revert COMMIT_ID
git push origin master
```

## Things to avoid

- **Don't edit the `deploy` branch.** Anything pushed there goes live within 5 minutes, and then the next build overwrites it.
- **Don't upload files to the server by hand.** Each deploy deletes anything on the live site that isn't in the build. Only `.htaccess`, `.well-known/`, and `cgi-bin/` are left alone.
- **Don't run link checkers or other scripts against the live site.** The host's bot protection can block your IP address. Check links on your local preview instead.

## For maintainers: the server side

This section needs SSH access to the Reclaim account. Replace `USER@HOST` with the account's login. None of it needs `sudo`.

| On the server | What it is |
|---|---|
| `~/site-pull.sh` | The script cron runs |
| `~/site-pull.log` | Every deploy and any errors |
| `~/site-deploy/` | The server's copy of the `deploy` branch |
| `~/.site-deploy.last` | The last commit copied successfully |
| `~/public_html/` | The live site |

The cron job, which runs every 5 minutes:

```text
*/5 * * * * /bin/bash $HOME/site-pull.sh >> $HOME/site-pull.log 2>&1 || tail -n 5 $HOME/site-pull.log
```

If a copy fails, it's retried on the next run, and cron emails the end of the log to the address set in cPanel under **Cron Jobs**. The script refuses to deploy a build that has no `index.html` or `docs/` folder, so an empty build can't wipe the site.

### Check the log

```bash
ssh USER@HOST 'tail -n 20 ~/site-pull.log'
```

### Preview what a deploy would change

This lists the changes without touching the live site:

```bash
ssh USER@HOST 'bash ~/site-pull.sh --dry-run'
```

### Copy the whole site again

Use this if files on the live site were changed or deleted by hand:

```bash
ssh USER@HOST 'rm -f ~/.site-deploy.last && bash ~/site-pull.sh >> ~/site-pull.log 2>&1; tail -n 5 ~/site-pull.log'
```

### Update the script

Changing `.github/scripts/site-pull.sh` in the repo doesn't change the server's copy. After you merge a change, install it and do a dry run:

```bash
ssh USER@HOST 'cat > ~/site-pull.sh && bash ~/site-pull.sh --dry-run' < .github/scripts/site-pull.sh
```

### Pause deploys

Run `crontab -e` on the server and put a `#` in front of the `site-pull.sh` line, or remove the job in cPanel under **Cron Jobs**. Pushes still build, but the live site stays as it is until you turn the job back on.

### Restore from a backup

To undo a content change, use [`git revert`](#undo-a-change) instead. Restore a backup only if that can't fix the problem.

1. [Pause deploys](#pause-deploys), or the next push will overwrite what you restore.
2. Restore the archive. **Warning:** this overwrites the current files in `public_html`.

   ```bash
   ssh USER@HOST 'tar xzf ~/public_html-backup-YYYY-MM-DD.tar.gz -C ~'
   ```

3. Fix the problem in the repo, then turn the cron job back on.
