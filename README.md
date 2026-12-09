# New Frameworks 
This repo is the documentation site for the [New Frameworks project](https://library.brown.edu/create/cds/portfolio/born-digital/). It is built in [Hugo](https://gohugo.io) and uses the [Hugo Book](https://github.com/alex-shpak/hugo-book) theme.

## Content
Images used in content are saved alongside their content. See the `content/docs/team` folder for an example: the text is in the `index.md` file, and the several .jpgs in the folder are referenced in the file. The team page has specific CSS for the grid layout.

## Deploying
There is a Workflow in `.github/workflows/hugo.yml` which auto-deploys updates to the `master` branch to Reclaim.