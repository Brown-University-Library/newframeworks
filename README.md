# New Frameworks 
This repo is the documentation site for the [New Frameworks project](https://library.brown.edu/create/cds/portfolio/born-digital/). It is built in [Hugo](https://gohugo.io) and uses the [Hugo Book](https://github.com/alex-shpak/hugo-book) theme.

## Content
Images used in content are saved alongside their content. See the `content/docs/team` folder for an example: the text is in the `index.md` file, and the several .jpgs in the folder are referenced in the file. The team page has specific CSS for the grid layout.

## Running it locally
You need [Hugo](https://gohugo.io/installation/) and [Go](https://go.dev/doc/install), which Hugo uses to download the theme. On a Mac:

```bash
brew install hugo go
```

Then, from the root of the repo:

```bash
hugo server
```

The site is at <http://localhost:1313> and updates as you save. Add `-D` to include draft pages.

## Deploying
Push to `master`, and the change is live within about 5 minutes of the build finishing. You don't need a server login.

1. GitHub Actions (`.github/workflows/hugo.yml`) builds the site and commits the result to the `deploy` branch.
2. A cron job on Reclaim checks that branch every 5 minutes and copies any changes to the live site, using `.github/scripts/site-pull.sh`.

Don't edit the `deploy` branch or upload files to the server by hand, because the next deploy overwrites them.

See [DEPLOYING.md](DEPLOYING.md) for step-by-step instructions, troubleshooting, how to undo a change, and server maintenance.
