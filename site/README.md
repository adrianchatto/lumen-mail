# Editing the Buddha Mail website

[Edit website copy](https://github.com/adrianchatto/lumen-mail/edit/main/site/content.md) · [See publishing status](https://github.com/adrianchatto/lumen-mail/actions/workflows/website.yml) · [Visit the site](https://adrianchatto.github.io/lumen-mail/)

## User manual

Edit [manual.md](manual.md) for the [searchable manual](https://buddhamail.chattoweb.com/#manual). Keep the level-two headings in order with the chapter IDs in build.mjs so bookmarks stay valid. Add subtopics as level-three headings. The manual publishes inside the homepage, including on the custom domain.

## Change the words

1. Open [content.md](content.md) in GitHub and select the pencil. The **Edit** view shows the section markers.
2. Change the text between the markers. Keep the lines that look like `<!-- hero -->` and the heading levels in place.
3. Use **Preview** to check the wording. Commit the change to `main`, or open a pull request for review.
4. The **Publish Buddha Mail website** workflow checks the page in Chrome and Docker. A successful build from `main` publishes automatically. A failed build keeps the last successful site online. Open the failed step to find the problem.

The first sections set the page title, search description, headline and buttons. The rest cover the Zen example, tool groups, everyday features, platform guides, FAQ and footer.

- Put asterisks around the accent words in a heading. Use `**bold**` for an app control and `[label](https://example.com/)` for a link.
- In `features`, each `###` heading creates a tab. Each `####` heading and its following text creates a tool in that tab. Three tools per tab works well.
- In `faq`, add a `###` question and leave a blank line before the answer. You can add paragraphs, lists and code blocks.
- In `examples`, add a `###` sender, a subject paragraph and a message paragraph. Use fictional mail. Keep the sections separated by blank lines.
- Keep `{{desktop}}` in install commands. It expands to the desktop release number. Release versions, filenames and the pinned source commit live in [platforms.mjs](platforms.mjs). Update the two source-link assertions in [test.mjs](test.mjs) when you change the commit. Package sizes and the public download base live in [dist/packages.js](dist/packages.js).

To undo a wording change, restore the previous text in `content.md` and commit it again. Editing the site does not release new software or install anything on a device.

## Custom domain

[The custom domain](https://buddhamail.chattoweb.com/) mirrors [GitHub Pages](https://adrianchatto.github.io/lumen-mail/). Edit the same Markdown file for both. Once GitHub finishes publishing, allow a few minutes for caches to refresh.

Cloudflare Pages serves the current page, scripts, stylesheet and artwork through [a small mirror](cloudflare/_worker.js). It requests only the listed public paths and ignores viewer cookies and query strings. If GitHub is unavailable or returns the wrong file type, Cloudflare has a copy from the last mirror deployment. The response header `X-Buddha-Source` identifies `github-pages` or `snapshot`.

A normal content edit needs no Cloudflare action. When adding asset paths, update both [the route list](cloudflare/_routes.json) and the mirror’s file list. Refresh the fallback after major releases. From `site`, build and test the site, then stage the files in a clean directory.

```sh
npm ci --ignore-scripts
npm test
out=$(mktemp -d)
cp dist/index.html dist/main.js dist/style.css dist/packages.js dist/*.png "$out/"
cp cloudflare/_worker.js cloudflare/_routes.json cloudflare/_headers cloudflare/404.html "$out/"
wrangler pages deploy "$out" --project-name buddhamail --branch zen-mirror-preview
```

Check the preview with `BUDDHA_URL=https://zen-mirror-preview.buddhamail.pages.dev/ node test.mjs`. Deploy the same directory to the project’s `main` branch after checking the preview. Use a local Cloudflare profile authorised for this project. No Cloudflare credential is stored in this repository.

## Preview locally

Use Node.js 24 and Chrome. From the repository root, run

```sh
cd site
npm ci --ignore-scripts
npm start
```

Open [the local preview](http://127.0.0.1:8765/). Run `npm run build` again after each edit, then refresh the browser. Run `npm test` to check the Markdown, demos, links and layouts.

`build.mjs` renders [content.md](content.md) into [template.html](template.html). The generated `dist/index.html` stays out of Git. The page includes the copy at build time and needs no GitHub token or Markdown parser in the browser. The app simulation, navigation controls and artwork live in the template and `dist` assets. The build embeds the riverside attachment from `art/` for the desktop and iPad mock inboxes. The image is cropped from the message attachment in the approved Buddha Mail desktop mockup. The framing landscape in `dist/mist.png` is a centre crop of `Brand/inbox-landscape.jpg`.

## Hosting and releases

The Pages workflow publishes only the generated HTML, styles, scripts and artwork. Changes on pull requests run checks without deploying. The previous `gh-pages` branch is retained as a snapshot. Editing that branch no longer updates the site.

The Docker build uses the same Markdown and template. From the repository root, run `docker compose -f site/compose.yaml up -d --build --wait` to rebuild a separate deployment. It listens on loopback port 18765 by default. The standalone Docker deployment updates when rebuilt.

For local installer testing, build desktop packages, put the iPhone ZIP in `iOS/build` and run `npm run refresh` from `site`. This switches `dist/packages.js` to local downloads. Keep the GitHub Releases base URL in the published version. The public build checks for that URL and excludes local downloads.
