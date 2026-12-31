# Browser extensions: build and publish

| Action | What it does |
|---|---|
| `actions/extension/build` | One target (`chrome`, also the package of Opera; `edge`; `firefox`): Node, `npm ci`, `npm run build:<target>`, version, zip |
| `actions/extension/chrome/publish` | Uploads and submits an update to the Chrome Web Store (API v2) |
| `actions/extension/edge/publish` | Updates and submits a product on Edge Add-ons (API v1.1) |
| `actions/extension/firefox/publish` | Submits to addons.mozilla.org with `web-ext sign` |

Opera has no publication API (manual upload of the `chrome` package). Safari is not covered.

## What the project provides

- `package.json` with the scripts `build:chrome`, `build:edge`, `build:firefox`, and a committed `package-lock.json`.
- `build:<target>` writes the extension, `manifest.json` included, into `dist/<target>/`.
- Firefox: `browser_specific_settings.gecko.id` in the manifest, and a README saying how to rebuild: the source archive holds
  the committed files of `working-directory` only, and the version of `manifest.json` is written after the build.

Node is the one of the runner when it matches `engines.node`, else `actions/node/setup` installs it. `npm ci` runs only when
the lockfile differs from the hash noted in `node_modules/.lockfile-hash`.

## Stores

The publish actions update an existing item: create it and its listing by hand first (Chrome, Edge; Firefox accepts a first
version with `amo-metadata`). Credentials, to keep in Vault:

| Store | Credentials | Where they come from |
|---|---|---|
| Chrome | publisher id, extension id, JSON key of a service account | Developer Dashboard (the service account is added under Account), Google Cloud |
| Edge | product id, client id, API key (expires) | Partner Center, Publish API |
| Firefox | JWT issuer, JWT secret | addons.mozilla.org, Manage API Keys |

## Example

The Vault paths are examples.

```yaml
jobs:
  firefox:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - id: build
        uses: pmeig/github-actions/actions/extension/build@main
        with:
          target: firefox
          working-directory: browser-extension
          version: 1.2.3
      - id: vault
        uses: pmeig/github-actions/actions/secret/vault@main
        with:
          role-id: ${{ secrets.VAULT_ROLE_ID }}
          secret-id: ${{ secrets.VAULT_SECRET_ID }}
          secrets: |
            pmeig/cicd/data/extension/firefox api_key | AMO_API_KEY;
            pmeig/cicd/data/extension/firefox api_secret | AMO_API_SECRET;
      - uses: pmeig/github-actions/actions/extension/firefox/publish@main
        with:
          package: ${{ steps.build.outputs.package }}
          sources: ${{ steps.build.outputs.sources }}
          api-key: ${{ fromJSON(steps.vault.outputs.secrets).AMO_API_KEY }}
          api-secret: ${{ fromJSON(steps.vault.outputs.secrets).AMO_API_SECRET }}
```

Chrome and Edge, after a `build` of their target:

```yaml
      - uses: pmeig/github-actions/actions/extension/chrome/publish@main
        with:
          package: ${{ steps.build.outputs.package }}
          publisher-id: ${{ fromJSON(steps.vault.outputs.secrets).CHROME_PUBLISHER_ID }}
          extension-id: ${{ fromJSON(steps.vault.outputs.secrets).CHROME_EXTENSION_ID }}
          service-account: ${{ fromJSON(steps.vault.outputs.secrets).CHROME_SERVICE_ACCOUNT }}
      - uses: pmeig/github-actions/actions/extension/edge/publish@main
        with:
          package: ${{ steps.build.outputs.package }}
          product-id: ${{ fromJSON(steps.vault.outputs.secrets).EDGE_PRODUCT_ID }}
          client-id: ${{ fromJSON(steps.vault.outputs.secrets).EDGE_CLIENT_ID }}
          api-key: ${{ fromJSON(steps.vault.outputs.secrets).EDGE_API_KEY }}
```
