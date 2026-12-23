###############################################################################
# Script: estimate_weighted_mnl.R 
# Purpose: 	Estimate a weighted multinomial logit in the tidymodels ecosystem using tidymodels 
# and nnet on 4 classes WITHOUT Clustering
# on DLRID for the validation. Unclassified are excluded.

# Although a little convoluted, it's nice to reuse the exiting tidymodels recipe. 
# This ensures that the data processing doesn't change accidentally
# it also gives access to the yardstick outputs.

# nnet::multinom() can handle weights, but parsnip says it doesn't. I'm not sure if I can
# pass in weights as an argument, so I'll just fit outside a workflow. It's less of a deal 
# Inputs:
#  - data_split (from tune_randomforest_nocluster.R)
#  - BSB.Classification.Recipe.R

# Outputs:
#  - final_fit results (recipe and estimatino results stored in a list)
#  - 
###############################################################################  

library("here")

# load tidyverse and related
library("tidyverse")
library("scales")
library("glue")

# load tidyverse and related
library("tidymodels")
library("butcher")
# load machine learning and estimation tools

library("nnet")

# load utilities
library("knitr")
library("kableExtra")
library("viridis")
library("vip")
library("conflicted")

#deal with conflicts
conflicts_prefer(dplyr::filter())
conflicts_prefer(dplyr::lag())
conflicts_prefer(purrr::discard())
conflicts_prefer(dplyr::group_rows())
conflicts_prefer(yardstick::spec())
conflicts_prefer(recipes::fixed())
conflicts_prefer(recipes::step())
conflicts_prefer(viridis::viridis_pal())
conflicts_prefer(vip::vi)
here::i_am("R_code/analysis/fit_random_forest/estimate_weighted_no_workflow_mnl.R")

# Set these two to control the size of the dataset. Useful for making sure code 
# works.
#Set up model type
modeltype<-"mnlW"
# OR "nocluster", or "fiveclass", or "noc5class" OR "standard" or mnl

search_type<-"Advanced"
# search_type in "Initial", "Prototype","Advanced")


source(here("R_code","analysis","helpers","modeltype_patterns.R"))
source(here("R_code","analysis","helpers","predict_byhand.R"))

# Only used with search_type<-"Prototype" -- how much data do you want in the dataset to prototype the code
testing_fraction<-.2			  
start_time<-Sys.time()

# Placeholder. use config to set options
# config<-config::get()
# threads<-config$numthreads

lbs_per_mt<-2204.62

#############################################################################
my_images<-here("images")
dir.create(here("results","mnl"))
descriptive_images<-here("images","descriptive")
exploratory_images<-here("images","exploratory")

#############################################################################
# Read in data and tuning results.
#############################################################################

# data vintage
vintage_string<-list.files(here("data_folder","main","commercial"), pattern=glob2rx("BSB_estimation_dataset*Rds"))
vintage_string<-gsub("BSB_estimation_dataset","",vintage_string)
vintage_string<-gsub(".Rds","",vintage_string)
data_vintage<-max(vintage_string)



mnl_fit_vintage<-format(Sys.Date())

#data_vintage<-as.character(Sys.Date())
################################################################################
# Read in data and tuning results.
################################################################################


# Pick up the most recent ranger tuning
tuning_vintage<-list.files(here("results","ranger"), pattern=glob2rx(glue("{tuning_pattern}*.Rds")))
tuning_vintage<-gsub(tuning_pattern,"",tuning_vintage)
tuning_vintage<-gsub(".Rds","",tuning_vintage)
tuning_vintage<-max(tuning_vintage)

# Assemble file names to read in data (same dataset as the nocluster dataset),
# name for the prepped recipe and name of the final mnl fit
data_save_name<-glue("{data_pattern}{tuning_vintage}.Rds")

fit_save_name<-glue("{final_pattern}{tuning_vintage}.Rds")

shortfit_save_name<-glue("S{final_pattern}{tuning_vintage}.Rds")



# Read in train data, don't look at validation data, immediately toss it.
data_split<-readr::read_rds(file=here("results","ranger",data_save_name))
# do not read in the validation (calibration) data
# it's reasonable to go back and stack the validation into the training set. We can think of the 
# RF as using the calibration set to fix the probabilities. the MNL doesn need to do that, so a 
# good test is to use that data in the training.
train_data <- training(data_split)
test_data  <- testing(data_split)

rm(data_split)

train_data<-train_data %>%
  mutate(state=forcats::fct_drop(state),
         weight_col = hardhat::frequency_weights(lndlb),
         LagSharePoundsSmall = replace_na(LagSharePoundsSmall, 0),
         LagSharePoundsMedium = replace_na(LagSharePoundsMedium, 0),
         LagSharePoundsLarge = replace_na(LagSharePoundsLarge, 0),
         LagSharePoundsJumbo = replace_na(LagSharePoundsJumbo, 0)
         )

test_data<-test_data %>%
  mutate(state=forcats::fct_drop(state),
         weight_col = hardhat::frequency_weights(lndlb),
         LagSharePoundsSmall = replace_na(LagSharePoundsSmall, 0),
         LagSharePoundsMedium = replace_na(LagSharePoundsMedium, 0),
         LagSharePoundsLarge = replace_na(LagSharePoundsLarge, 0),
         LagSharePoundsJumbo = replace_na(LagSharePoundsJumbo, 0)
  )


train_data<-train_data %>%
  select(-c(price,priceR_CPI, dlrid, myl_id))


train_raw_rows<-nrow(train_data)

train_pounds<-train_data %>%
  summarise(pounds=sum(lndlb, na.rm=TRUE)) %>%
  mutate(pounds=round(pounds/1000000, digits=3)) %>%
  pull(pounds)

message(glue("Train data had {train_raw_rows} rows (transaction) and {train_pounds} M lbs."))


# # Recipe definition
# 
# The recipe simply defines the dataset, outcome (reponse, y) variable, id variables,
# and predictor variables.
source(here("R_code", "analysis", "fit_random_forest", "BSB.Classification.Recipe.R"))

# Un-order ordered factors so model.matrix() uses treatment contrasts (i.year analogue)
mnl_recipe <- BSB.Classification.Recipe %>%
  
  step_unorder(all_ordered_predictors()) %>%
  step_normalize(all_numeric_predictors())

# nnet::multinom() optimizer controls
# NOTE: defaults are maxit = 100, reltol = 1e-8, MaxNWts = 1000
nnet_maxit <- 500
nnet_reltol <- 1e-8
nnet_maxnwts <- 10000

class_and_probs_metrics <- metric_set(brier_class, mn_log_loss, roc_auc)

###################################################
### Train recipe and bake training data
###################################################

# retain = FALSE: the prepped recipe does not keep a copy of the processed
# training set, so the saved object stays small
# NOTE: bake(new_data = train_data) does NOT apply steps with skip = TRUE.
#       The workflow fit on the retained (juiced) data, which DOES apply them.
#       The two are identical only if the recipe has no skip = TRUE steps.
#       If it has any, use retain = TRUE and bake(mnl_prepped, new_data = NULL, ...)
#       to build baked_train.
mnl_prepped <- prep(mnl_recipe, training = train_data, retain = FALSE)

baked_train <- bake(
  mnl_prepped,
  new_data = train_data,
  all_outcomes(),
  all_predictors(),
  has_role("case_weights")
) %>%
  mutate(weight_col = as.double(weight_col))


baked_test <- bake(
  mnl_prepped,
  new_data = test_data,
  all_outcomes(),
  all_predictors(),
  has_role("case_weights")
) %>%
  mutate(weight_col = as.double(weight_col))


message("Fitting a model 1 with prices")
# decay = 0 is the unpenalized MLE (parsnip's penalty = 0)

mnl_engine <- nnet::multinom(
  market_desc ~ . - weight_col,
  data = baked_train,
  decay = 0,
  Hess = FALSE,
  maxit = nnet_maxit,
  weights=weight_col,
  reltol = nnet_reltol,
  MaxNWts = nnet_maxnwts,
  trace = TRUE # set to FALSE to supress the optimizer progress
)

# 0 = converged; 1 = hit maxit (raise nnet_maxit and refit)
print(mnl_engine$convergence)

if(mnl_engine$convergence==1){
  message("We hit the max iterations without converging. Optimum not achieved.")
  message("Consider rescaling some variables and re-fitting (step_center() or step_normalize()")
  message("Examine the likliehood")
}
print(summary(mnl_engine))


# Save the prepped recipe with the model; it is needed to bake new data before predict()
# NOTE: the multinom object stores n x K fitted values and residuals, so this file is large
write_rds(
  list(recipe = mnl_prepped, model = mnl_engine),
  file = here("results", "mnl", fit_save_name)
)


message("Finished fitting a model 1 with prices")


################################################################################
# predict in and out of sample for the unweighted models
# compute model performance metrics
################################################################################
# Predict in sample
# n x K probability matrix (K > 2); columns are named by outcome level
train_prob_mat <- predict(mnl_engine, newdata = baked_train, type = "probs")

# Probability columns must be in levels(market_desc) order for multiclass yardstick metrics
stopifnot(identical(colnames(train_prob_mat), levels(train_data$market_desc)))

# Name columns as parsnip did (.pred_<level>)
prob_names <- paste0(".pred_", colnames(train_prob_mat))

train_preds <- train_prob_mat %>%
  as_tibble() %>%
  rename_with(\(x) paste0(".pred_", x)) %>%
  bind_cols(train_data %>% select(c(market_desc, weight_col)))

# yardstick drops NA rows silently (na_rm = TRUE), so stop here instead
stopifnot(
  nrow(train_preds) == nrow(train_data),
  !anyNA(train_preds[prob_names])
)

train_metrics <- train_preds %>%
  class_and_probs_metrics(truth = market_desc, all_of(prob_names)) %>%
  mutate(
    sample = "train",
    weight = "yes"
)
test_prob_mat <- predict(mnl_engine, newdata = baked_test, type = "probs")

# Probability columns must be in levels(market_desc) order for multiclass yardstick metrics
stopifnot(identical(colnames(test_prob_mat), levels(test_data$market_desc)))

test_preds <- test_prob_mat %>%
  as_tibble() %>%
  rename_with(\(x) paste0(".pred_", x)) %>%
  bind_cols(test_data %>% select(c(market_desc, weight_cod)))

test_metrics <- test_preds %>%
  class_and_probs_metrics(truth = market_desc, all_of(prob_names), case_weights=weight_col) %>%
  mutate(
    sample = "test",
    weight = "yes"
  )


mnl_metrics <- bind_rows(train_metrics,test_metrics) %>%
  select(.metric, .estimator, sample, weight, .estimate) %>%
  pivot_wider(names_from = sample, values_from = .estimate)


message("Multinomial logit in-sample prediction metrics (weighted model)")
mnl_metrics


message("Plotting ROC curves")

################################################################################
# plot ROC curves
################################################################################
p<-roc_curve(train_preds,truth=market_desc, case_weights=weight_col,
          any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_train_W_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = p,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)

p<-roc_curve(test_preds,truth=market_desc, case_weights=weight_col,
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_test_W_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = p,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)


################################################################################


################################################################################
################################################################################
# Fit a model without Prices
################################################################################
################################################################################
mnl_recipe.short <- BSB.Classification.Recipe %>%
  step_rm(Price_Diff_J, Price_Diff_L, Price_Diff_M) %>%
  step_unorder(all_ordered_predictors()) %>%
  step_normalize(all_numeric_predictors())

mnl_prepped <- prep(mnl_recipe.short, training = train_data, retain = FALSE)

baked_train <- bake(
  mnl_prepped,
  new_data = train_data,
  all_outcomes(),
  all_predictors(),
  has_role("case_weights")
) %>%
  mutate(weight_col = as.double(weight_col)
)

baked_test <- bake(
  mnl_prepped,
  new_data = test_data,
  all_outcomes(),
  all_predictors(),
  has_role("case_weights")
) %>%
  mutate(weight_col = as.double(weight_col)
)

# decay = 0 is the unpenalized MLE (parsnip's penalty = 0)
# trace = FALSE matches parsnip's default; set TRUE to print optimizer progress
mnl_engine.short <- nnet::multinom(
  market_desc ~ . - weight_col,
  data = baked_train,
  decay = 0,
  Hess = TRUE,
  maxit = nnet_maxit,
  weights=weight_col,
  reltol = nnet_reltol,
  MaxNWts = nnet_maxnwts,
  trace = FALSE
)

# 0 = converged; 1 = hit maxit (raise nnet_maxit and refit)
print(mnl_engine.short$convergence)
print(summary(mnl_engine.short))


# Save the prepped recipe with the model; it is needed to bake new data before predict()
# NOTE: the multinom object stores n x K fitted values and residuals, so this file is large
write_rds(
  list(recipe = mnl_prepped, model = mnl_engine.short),
  file = here("results", "mnl", shortfit_save_name)
)




################################################################################
# predict in and out of sample  models
# compute model performance metrics
################################################################################
# Predict in sample
# n x K probability matrix (K > 2); columns are named by outcome level
train_prob_mat <- predict(mnl_engine.short, newdata = baked_train, type = "probs")

# Probability columns must be in levels(market_desc) order for multiclass yardstick metrics
stopifnot(identical(colnames(train_prob_mat), levels(train_data$market_desc)))

# Name columns as parsnip did (.pred_<level>)
prob_names <- paste0(".pred_", colnames(train_prob_mat))

train_preds <- train_prob_mat %>%
  as_tibble() %>%
  rename_with(\(x) paste0(".pred_", x)) %>%
  bind_cols(train_data %>% select(c(market_desc, weight_col)))

# yardstick drops NA rows silently (na_rm = TRUE), so stop here instead
stopifnot(
  nrow(train_preds) == nrow(train_data),
  !anyNA(train_preds[prob_names])
)

train_metrics.short <- train_preds %>%
  class_and_probs_metrics(truth = market_desc, all_of(prob_names), case_weights=weight_col) %>%
  mutate(
    sample = "train",
    weight = "yes"
  )
test_prob_mat <- predict(mnl_engine.short, newdata = baked_test, type = "probs")

# Probability columns must be in levels(market_desc) order for multiclass yardstick metrics
stopifnot(identical(colnames(test_prob_mat), levels(test_data$market_desc)))

test_preds <- test_prob_mat %>%
  as_tibble() %>%
  rename_with(\(x) paste0(".pred_", x)) %>%
  bind_cols(test_data %>% select(c(market_desc, weight_col)))

test_metrics.short <- test_preds %>%
  class_and_probs_metrics(truth = market_desc, all_of(prob_names), case_weights=weight_col) %>%
  mutate(
    sample = "test",
    weight = "yes"
  )


mnl_metrics.short <- bind_rows(train_metrics.short,test_metrics.short) %>%
  select(.metric, .estimator, sample, weight, .estimate) %>%
  pivot_wider(names_from = sample, values_from = .estimate)


message("Multinomial logit in-sample prediction metrics (weighted model)")
mnl_metrics.short


message("Plotting ROC curves")

################################################################################
# plot ROC curves
################################################################################
p<-roc_curve(train_preds,truth=market_desc, case_weights=weight_col,
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_train_shortW_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = p,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)

p<-roc_curve(test_preds,truth=market_desc, case_weights=weight_col,
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_test_shortW_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = p,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)


################################################################################



message("Done with plotting")

message("All done with the weighted model in estimate_weighted_mnl.R")


end_time<-Sys.time()
end_time

sessionInfo()
