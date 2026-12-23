# Checkout example

A small shop page and two scripts that ask FeatureGate what to show. Start FeatureGate with its demo workspace first, then get a staging key:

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

## Automatic brake (Ruby SDK)

```sh
docker compose exec -e FEATUREGATE_API_KEY=... web ruby examples/checkout/brake.rb
```

This plays a shop whose new recommendations fail for 20% of the customers who get them, and for 1% of everyone else. The demo workspace has a rollout of `recommendations` in staging with a brake that puts everyone back. Open it under **Releases** and watch the numbers arrive. After about a minute the brake stops the rollout, and the script says when nobody gets the feature any more.

Pass another percentage to see how the brake reacts, for example `brake.rb 5`. It gives up after three minutes, and a small difference takes longer than that to be sure about.

The rollout is over after that. To run the script again, plan another one for `recommendations` in staging, with a brake, and run its first step.

The customers and failures are made up. The flag, the reports and the brake are real.
