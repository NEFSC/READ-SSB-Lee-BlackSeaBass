#' @title comm_len_query
#' @description Query commercial length data from the stockeff database
#' @param species_itis A string specifying a single itis code to query stockeff 
#' @param fyr A numeric value specifying the first year to query stockeff data for
#' @param lyr A numeric value specifying the last year to query stockeff data for
#' @param connection the connection information to access stockeff using sql 
#'
#' @return A data frame of the landings at age 
#' @return A data frame of the number of length samples by year, semester, and stock abbreviation
#' \itemize{
#'   \item{YEAR}
#'   \item{SEMESTER}
#'   \item{STOCK_ABBREV} 
#'   \item{NUM_LEN_SAMPLE}
#' }
#' @examples
#' CAA<- comm_len_query(species_itis = '167687',
#'                             fyr = 1989,
#'                             lyr = 2024,
#'                             connection = connection)

# Library and Source Code/Functions
library(ROracle)
library(tidyverse)
library(here)
library(glue)
library(conflicted)
conflicts_prefer(dplyr::filter())

species_itis = '167687'
fyr = 1989
lyr = 2025

# This source gives the needed db1 variable for code below:
# (Hidden for github version)

market.query <- paste0("select nespp4,market_desc ",
                       "from stockeff_pre_prod.v_cf_area_market_sex_s ",
                       "where species_itis in (", species_itis, ")")
market.res <- fetch(dbSendQuery(db1, market.query))
market.res <- market.res %>% distinct()


# Query the commercial length information:
comm.len.qry <- paste0("select year, month, qtr, area, stock_abbrev, nespp4, sex, length, port, state, port_name, negear, gearnm, link, alevel, no_at_length ",
                        "from stockeff_pre_prod.mv_cf_stock_data_length_o ",
                        "where species_itis in (", species_itis, ") and year >= ", fyr, " and year <= ", lyr,
                        " order by year, stock_abbrev, month", sep="")
comm.len.res <- fetch(dbSendQuery(db1, comm.len.qry))

head(comm.len.res)
dim(comm.len.res)

comm.len.res.year.area.summary <- comm.len.res %>% group_by(YEAR,STOCK_ABBREV,NESPP4) %>% summarise(LENGTHS = sum(NO_AT_LENGTH)) %>% full_join(market.res) %>% select(-NESPP4)
comm.len.res.year.area.summary.by.mkt <- comm.len.res.year.area.summary %>% pivot_wider(names_from=MARKET_DESC,values_from=LENGTHS) %>% group_by(YEAR,STOCK_ABBREV) %>% arrange(STOCK_ABBREV) %>% select(YEAR,STOCK_ABBREV,SMALL,`MEDIUM OR SELECT`,LARGE,JUMBO,UNCLASSIFIED)
write.csv(comm.len.res.year.area.summary.by.mkt, here("data_folder","raw","comm.len.res.year.area.summary.by.mkt.csv"), row.names = FALSE)

# Query the commercial age information:
comm.age.qry <- paste0("select year, month, qtr, area, stock_abbrev, nespp4, sex, length, port, state, port_name, negear, gearnm, link, alevel, age, no_at_age ",
                       "from stockeff_pre_prod.mv_cf_stock_data_age_o ",
                       "where species_itis in ", species_itis, " and year <= ", lyr,
                       " order by year, stock_abbrev, month", sep="")
comm.age.res <- fetch(dbSendQuery(db1, comm.age.qry))

head(comm.age.res)

comm.age.res.year.area.summary <- comm.age.res %>% group_by(YEAR,STOCK_ABBREV,NESPP4) %>% summarise(AGES = sum(NO_AT_AGE)) %>% full_join(market.res) %>% select(-NESPP4)
comm.age.res.year.area.summary.by.mkt <- comm.age.res.year.area.summary %>% pivot_wider(names_from=MARKET_DESC,values_from=AGES) %>% group_by(YEAR,STOCK_ABBREV) %>% arrange(STOCK_ABBREV) %>% select(YEAR,STOCK_ABBREV,SMALL,`MEDIUM OR SELECT`,LARGE,JUMBO,UNCLASSIFIED)
write.csv(comm.age.res.year.area.summary.by.mkt, here("data_folder","raw","comm.age.res.year.area.summary.by.mkt"), row.names = FALSE)


