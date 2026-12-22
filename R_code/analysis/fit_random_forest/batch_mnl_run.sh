#!/bin/bash
set -e
set -o pipefail
# batch file to run and log the mnl
# Run from the project root.
#
# set -e            : abort the batch as soon as any step fails.
# set -o pipefail   : make a failing Rscript visible through the `| tee` pipeline,
#                     instead of the pipeline reporting tee's (successful) status.
# && between steps  : each step only starts if the previous one succeeded. This is
#                     belt-and-braces with set -e, but it keeps the dependency
#                     explicit and survives someone removing set -e later.
#
# tee cannot create directories. Without this the first step would abort the whole
# run on a fresh checkout, because ./results/ranger does not exist yet.
mkdir -p ./results/mnl

# Fit
 Rscript --no-save --no-restore --verbose \
   ./R_code/analysis/fit_random_forest/estimate_mnl.R \
   2>&1 | stdbuf -oL -eL tee ./results/mnl/estimate_mnl.log &&


# Fit
 Rscript --no-save --no-restore --verbose \
   ./R_code/analysis/fit_random_forest/estimate_weighted_no_workflow_mnl.R \
   2>&1 | stdbuf -oL -eL tee ./results/mnl/estimate_weighted_no_workflow_mnl.log &&


# This success message is deliberately the LAST link of the && chain, not a
# separate statement. set -e does not abort on a failure that happens partway
# through a && list (POSIX exempts every command except the one after the final
# &&), so a trailing standalone echo would still run after a failed step and
# report success with exit status 0. Chaining it means a failed step skips the
# message, and the chain's non-zero status becomes the script's exit status.
echo "batch_mnl_run.sh: all steps completed successfully."




########################
# Next steps (deliberately not in pipeline):


#  render the manuscript -
# Rscript -e "rmarkdown::render('writing/Economic_informed_stock_assessments.Rmd', output_format='pdf_document')"


