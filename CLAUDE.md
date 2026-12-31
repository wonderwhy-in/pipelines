# Pipelines

This Repo just manages deployments.

Everything is under `.github/`: workflows, actions, legs, e2e.

Workflows starting with `x_` are reusable (`workflow_call`), not dispatched.

0_Deploy is the one run per commit: it calls X_Backend_Pipeline and X_Web_Pipeline (tests + QA deploy), runs the web E2E once, then the two prod deploys. Its report job marks the wonderWhy commit with the status `QA app` (`.github/report/report.sh`, tests next to it; secret `QA_REPORT_KEY`), and wonderWhy reads the `qa_passed_*` jobs to decide what may go to prod, so keep their ids and names and the job id `report`. The build and ship steps of the backend and web deploys live in wonderWhy (`.github/actions`), taken from its main. Each prod deploy waits for approval, given here or by wonderWhy's 0_Deploy, which finds the jobs by their ids `prod_backend` and `prod_web` and the environment `magnum`: keep those. The web QA deploy keeps its zip 7 days as the artifact `web-<sha>` and the web prod deploy of the same run ships it (`.github/web_zip`, tests there); never upload the backend package, artifacts of a public repo are public.

0_Deploy_Agent and 0_Deploy_Connector deploy to QA, then to prod after approval, and their report job marks the commit `QA agents` or `QA connector` with the same script and secret. wonderWhy starts and reads them, so keep: the file names, the input `branch`, the run titles `Deploy_Agents_-_<branch>` and `Deploy_Connector_-_<branch>`, the job ids `qa_passed_agents`, `qa_passed_connector` and `report`, the job names `qa_passed agents <sha>` and `qa_passed connector <sha>`, prod job ids that start with `deploy_prod` and the environment `magnum`. A new prod job there needs that start, and a new QA job belongs in the needs of the verdict.

The pipelines 1_Branch_Check calls (x_backend_pipeline, x_web_pipeline, 0_deploy_mobile, 0_deploy_agent, 0_deploy_connector, 0_tally_sync_pipeline) take `tests_only: true`: their test jobs run and every deploy or store job is skipped. 1_Branch_Check does this to test a wonderWhy branch without deploying it; its folder map is `.github/actions/branch_stacks/branch_stacks.sh` (tests next to it). A new deploy job in any of them needs `if: ${{ !inputs.tests_only }}`.

1_Branch_Check runs only the tests a branch's changes need, down to the job and the E2E leg: backend, web, mobile and web_e2e_journey take an `only` input (empty = everything, so main and Deploy runs are unchanged). A changed test file runs only the legs that use it, plus its app's lint. A new test job in those pipelines needs an `if:` on `inputs.only` like its neighbours, or it runs on every branch. A new kind of long test job needs a `(plan)` job and its name in the `long_jobs` that 0_Deploy and 1_Branch_Check pass, so the short jobs queue behind it (`.github/e2e/long_jobs_queued.sh`).
The matrix legs live in `.github/legs/*.json` (web journeys, android E2E, backend functional), read by `.github/actions/pick_legs` and by the folder map. Add or change a leg there, not in the workflow.
A path the folder map has no rule for (a new folder) turns the plan red. Ask the user which tests it needs, then add the rule and a test line; never default it to everything.

/land runs 1_Branch_Check in the land account's copy of this repo, wonderwhyland/pipeline, so land checks use that account's runners and not this account's job slots. 4_Mirror_To_Land pushes main there on every push. The copy has one secret, REPO_READ_TOKEN: a test job that needs another secret must get it there too. Never put deploy secrets there. A scheduled workflow that must run only here needs `if: github.repository == 'wonderwhy-in/pipelines'`.

Never trigger prod pipeline, or app publish, without manual intervention. 
E2E suites: each wonderWhy `functional-test/suites/<suite>.json` becomes a CI leg at run time (`.github/actions/e2e_suites`, tests next to it): web in `web_e2e_journey.yml` (packed with the journeys into runners, job `runner`; a runner compiles each app once for all its legs, see `.github/e2e/run_units.sh`, and the repo variable `E2E_COMPILE_ONCE=false` goes back to a compile per leg), android in `0_deploy_mobile.yml` (job `android_suites`, which the store promotions need). A new suite needs no edit here.
