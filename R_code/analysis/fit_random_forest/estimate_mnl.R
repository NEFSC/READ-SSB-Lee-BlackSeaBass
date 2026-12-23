###############################################################################
# Script: estimate_mnl.R 
# Purpose: 	Estimate a multinomial logit in the tidymodels ecosystem using tidymodels 
# and nnet on 4 classes WITHOUT Clustering
# on DLRID for the validation. Unclassified are excluded.

# Although a little convoluted, it's nice to reuse the exiting tidymodels recipe 
# and workflow. This ensures that the data processing doesn't change accidentally
# it also gives access to the yardstick outputs.

# Inputs:
#  - data_split (from tune_randomforest_nocluster.R)
#  - BSB.Classification.Recipe.R
#  - BSB.Workflow.Setup.R

# Outputs:
#  - pdfs of ROC curves


# Note this is intended to be called with Rscript from unix and results go to a log file.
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
here::i_am("R_code/analysis/fit_random_forest/estimate_mnl.R")

# Set these two to control the size of the dataset. Useful for making sure code 
# works.
#Set up model type
modeltype<-"mnl"
# OR "nocluster", or "fiveclass", or "noc5class" OR "standard" or mnl

search_type<-"Prototype"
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
Wfit_save_name<-glue("W{final_pattern}{tuning_vintage}.Rds")

shortfit_save_name<-glue("S{final_pattern}{tuning_vintage}.Rds")
shortWfit_save_name<-glue("SW{final_pattern}{tuning_vintage}.Rds")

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
         LagSharePoundsSmall = replace_na(LagSharePoundsSmall, 0),
         LagSharePoundsMedium = replace_na(LagSharePoundsMedium, 0),
         LagSharePoundsLarge = replace_na(LagSharePoundsLarge, 0),
         LagSharePoundsJumbo = replace_na(LagSharePoundsJumbo, 0)
         )

test_data<-test_data %>%
  mutate(state=forcats::fct_drop(state),
         LagSharePoundsSmall = replace_na(LagSharePoundsSmall, 0),
         LagSharePoundsMedium = replace_na(LagSharePoundsMedium, 0),
         LagSharePoundsLarge = replace_na(LagSharePoundsLarge, 0),
         LagSharePoundsJumbo = replace_na(LagSharePoundsJumbo, 0)
  )


#train_data$rand<-runif(nrow(train_data))

#train_data<-train_data %>%
#  dplyr::filter(rand<=testing_fraction)%>%
#  select(-rand)


train_raw_rows<-nrow(train_data)

train_data<-train_data %>%
  select(-c(price,priceR_CPI, dlrid, myl_id))

# # Recipe definition
# 
# The recipe simply defines the dataset, outcome (reponse, y) variable, id variables,
# and predictor variables.
source(here("R_code","analysis","fit_random_forest","BSB.Classification.Recipe.R"))

# un-order and normalize to speed up fit.
mnl_recipe <- BSB.Classification.Recipe %>%
  step_unorder(all_ordered_predictors()) %>%
  step_normalize(all_numeric_predictors())



# nnet::multinom() optimizer controls
# NOTE: defaults are maxit = 100, reltol = 1e-8, MaxNWts = 1000. 
nnet_maxit <- 500
nnet_reltol <- 1e-8
nnet_maxnwts <- 10000


# configure the final_spec
# penalty = 0 -> decay = 0 -> classical (unpenalized) MLE
# mixture omitted: not used by the nnet engine
mnl_spec <- multinom_reg(penalty = 0) %>%
  set_mode("classification") %>%
  set_engine(
    "nnet",
    Hess = TRUE,
    maxit = !!nnet_maxit,
    reltol = !!nnet_reltol,
    MaxNWts = !!nnet_maxnwts
  )

#Print the mnl call call
translate(mnl_spec)

#Not currently used for training, but keeping it around
class_and_probs_metrics <- metric_set(brier_class,mn_log_loss, roc_auc)

# Assemble workflow
mnl_wf <- workflow() %>%
  add_recipe(mnl_recipe) %>%
  add_model(mnl_spec)

#################################
# Estimating model 1 
#################################
# fit the model on the original data
mnl_fit <- fit(mnl_wf, data = train_data)
mnl_engine <- extract_fit_engine(mnl_fit)
message("model 1 finished")
summary(mnl_engine)


write_rds(mnl_fit, file=here("results","mnl", fit_save_name))



# 
# 
# baked_train <- extract_recipe(mnl_fit) %>%
#   bake(new_data = train_data)
# 
# # Cross-tab the first_dlr_yr vs market_desc. Not all 0 or 1?
# baked_train %>%
#   count(first_dlr_year, market_desc)

################################################################################
# predict in and out of sample for the unweighted models
# compute model performance metrics
################################################################################
# Predict in sample
train_preds <- predict(mnl_fit, new_data = train_data, type = "prob") %>%
  bind_cols(train_data %>% select(c(market_desc,lndlb)) )

prob_names<-colnames(train_preds) 
prob_names<-grep("^\\.pred_", prob_names, value=TRUE)
prob_names<-grep("^\\.pred_class", prob_names, value=TRUE, invert=TRUE)

train_metrics <- train_preds %>%
  class_and_probs_metrics(truth = market_desc, starts_with(".pred_")) %>%
  mutate(sample = "train",
         weight="none")

train_metrics_lbs <- train_preds %>%
  class_and_probs_metrics(truth = market_desc, starts_with(".pred_"),case_weights=lndlb) %>%
  mutate(sample = "train",
         weight="pounds")

test_preds <- predict(mnl_fit, new_data = test_data, type = "prob") %>%
  bind_cols(test_data %>% select(c(market_desc, lndlb)))

test_metrics <- test_preds %>%
  class_and_probs_metrics(truth = market_desc, starts_with(".pred_")) %>%
  mutate(sample = "test",
         weight="none")

test_metrics_lbs <- test_preds %>%
  class_and_probs_metrics(truth = market_desc, starts_with(".pred_"), case_weights=lndlb) %>%
  mutate(sample = "test",
         weight="pounds")


mnl_metrics <- bind_rows(train_metrics, train_metrics_lbs,test_metrics, test_metrics_lbs) %>%
  select(.metric, .estimator, sample, weight, .estimate) %>%
  pivot_wider(names_from = sample, values_from = .estimate)


message("Multinomial logit in-sample prediction metrics (unweighted model)")
mnl_metrics

################################################################################
# plot ROC curves
################################################################################
p<-roc_curve(train_preds,truth=market_desc, 
          any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_train_UW_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = p,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)

q<-roc_curve(train_preds,truth=market_desc, case_weights=lndlb,
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_train_UWpounds_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = q,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)


p<-roc_curve(test_preds,truth=market_desc, 
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_test_UW_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = p,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)

q<-roc_curve(test_preds,truth=market_desc, 
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_test_UW_pounds_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = q,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)

message("model 1 plotting finished")
################################################################################


################################################################################
################################################################################
# Fit a model without Prices
################################################################################
################################################################################
mnl_recipe.short <-mnl_recipe %>%
  step_rm(Price_Diff_J, Price_Diff_L, Price_Diff_M)

mnl_recipe.short.summary2<-mnl_recipe.short %>%
  summary() %>%
  arrange(source,role, variable)

mnl_wf.short <- workflow() %>%
  add_recipe(mnl_recipe.short) %>%
  add_model(mnl_spec)

# fit the model on the original data
message("Fitting model without prices")
mnl_fit.short <- fit(mnl_wf.short, data = train_data)
mnl_engine.short <- extract_fit_engine(mnl_fit.short)
summary(mnl_engine.short)

write_rds(mnl_fit.short, file=here("results","mnl", shortfit_save_name))

message("Finished Fitting model without prices")

################################################################################
# Predictions and performance metrics
################################################################################

message("Predictions after model fit")

train_preds.short <- predict(mnl_fit.short, new_data = train_data, type = "prob") %>%
  bind_cols(train_data %>% select(c(market_desc, lndlb)))

train_metrics.short <- train_preds.short %>%
  class_and_probs_metrics(truth = market_desc, starts_with(".pred_")) %>%
  mutate(sample = "train",
         weight="none")

train_metrics_lbs.short <- train_preds %>%
  class_and_probs_metrics(truth = market_desc, starts_with(".pred_"),case_weights=lndlb) %>%
  mutate(sample = "train",
         weight="pounds")

test_preds.short <- predict(mnl_fit, new_data = test_data, type = "prob") %>%
  bind_cols(test_data %>% select(c(market_desc, lndlb)))

test_metrics.short <- test_preds.short %>%
  class_and_probs_metrics(truth = market_desc, starts_with(".pred_")) %>%
  mutate(sample = "test",
         weight="none")

test_metrics_lbs.short <- test_preds.short %>%
  class_and_probs_metrics(truth = market_desc, starts_with(".pred_"), case_weights=lndlb) %>%
  mutate(sample = "test",
         weight="pounds")



mnl_metrics.short <- bind_rows(train_metrics.short, train_metrics_lbs.short, test_metrics.short,test_metrics_lbs.short) %>%
  select(.metric, .estimator, sample, weight, .estimate) %>%
  pivot_wider(names_from = sample, values_from = .estimate)


message("Multinomial logit in-sample prediction metrics from the model with no prices (Unweighted):")
mnl_metrics.short

################################################################################
# ROC curve plots 
################################################################################
message("Plotting ROC curves")

p<-roc_curve(train_preds.short,truth=market_desc, 
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_trainshort_UW_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = p,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)


q<-roc_curve(train_preds.short,truth=market_desc,case_weights=lndlb, 
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_train_lbs_short_UW_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = q,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)


p<-roc_curve(test_preds.short,truth=market_desc, 
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_testshort_UW_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = p,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)


q<-roc_curve(test_preds.short,truth=market_desc, case_weights=lndlb,
             any_of(prob_names)
) %>% autoplot()

ggsave(here("results","mnl",glue("roc_testshort_lbs_UW_{modeltype}{mnl_fit_vintage}.pdf")),
       plot   = q,
       width  = 87,   # 
       height = 87,
       units  = "mm",
       device = cairo_pdf)


message("ROC Curves done")

message("All done")


end_time<-Sys.time()
end_time

sessionInfo()
