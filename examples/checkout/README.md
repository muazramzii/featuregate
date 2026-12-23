# Checkout example

A small shop page and a script that ask FeatureGate what to show. Start FeatureGate with its demo workspace first, then get a staging key:

```sh
docker compose exec web bin/rails demo:key
```

The key is valid for seven days and is shown once.

## Page (TypeScript SDK)

```sh
npm --prefix sdk/typescript ci
npm --prefix examples/checkout install
FEATUREGATE_API_KEY=... npm --prefix examples/checkout start
```

In PowerShell, set the key with `$env:FEATUREGATE_API_KEY = "..."` before `npm start`.

Open http://localhost:4000 and click through the customers. Each one keeps the same button. Then turn `new-checkout` off for staging in the dashboard and reload the page. Stop FeatureGate and reload again: the page still works, with its own defaults.

## Split (Ruby SDK)

```sh
FEATUREGATE_API_KEY=... ruby examples/checkout/rollout.rb 200
```

This evaluates both flags for 200 customers and prints how many got each variation. Without Ruby on your computer, run it in the container:

```sh
docker compose exec -e FEATUREGATE_API_KEY=... web ruby examples/checkout/rollout.rb 200
```
