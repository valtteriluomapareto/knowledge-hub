# Uplink website

The four public pages and custom 404 are built with Astro and plain CSS. The artwork comes from the [Uplink Paper file](https://app.paper.design/file/01MABVY6RH9G3CKC7W5NVAKQDF/PaA). The site serves its own fonts and images. The editor on the homepage is an illustration. The website never asks for a GitHub token.

## Run locally

Use Node 22.23.4 or newer and run these commands from `website/`.

```sh
npm ci
npm run dev
```

Open the URL printed by Astro, including the `/uplink/` prefix. Run `npm run format` to apply Prettier. Use `npm run format:check` and `npm run validate` before submitting. Validation checks Astro types, builds the site and checks internal links, assets, page metadata and sitemap entries. Use `npm run preview` to serve the production build.

## Deployment

The website workflows are independent of the iOS build. Website CI checks pull requests and tests a second repository name. On main, the deployment workflow validates and publishes only `website/dist` through GitHub Pages. Choose GitHub Actions as the repository’s Pages source before the first deployment. You can also run the deployment workflow manually on main.

The default address is https://valtteriluomapareto.github.io/uplink/. GitHub Actions supplies the owner and repository through `GITHUB_REPOSITORY`. Keep internal links under that base using `href()` in `src/site.ts`.

## Release checklist

- Review `src/pages/privacy.astro` with the publisher, including data practices, support email handling, retention and the effective date. It is visibly a draft and still publicly accessible if deployed. When approved, update the draft label, remove the page’s noindex flag and sitemap exclusion, and adjust the corresponding assertions in `scripts/check-site.mjs`.
- Once the app is available, set the repository variable `PUBLIC_APP_STORE_URL` to the verified App Store URL and rerun Deploy Website on main. Without it, the site displays a coming-soon message.
- Check the setup and recovery instructions against the released app. Verify support email, GitHub links, keyboard navigation and narrow-screen layout before launch.
