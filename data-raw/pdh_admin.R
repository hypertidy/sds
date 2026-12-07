## Pacific Data Hub (SPC) census admin boundaries -> sds registry rows
##
## Build-time only: needs jsonlite and gdalraster, neither of which is an sds
## dependency. Run from the package root:
##
##   Rscript data-raw/pdh_admin.R            # print the candidate rows
##   Rscript data-raw/pdh_admin.R --write    # also append new rows to the registry
##
## The Pacific Data Hub catalogue is CKAN. Admin boundary datasets are named
## <year>_<country>_..._admin_boundaries, and their resources are files named
## <year>_<source>_<iso3>_<level>_<epsg>.<ext>. One registry row is made per
## country, level and year, preferring a GeoPackage resource over GeoJSON.
## Each candidate is opened with GDAL before it is kept.

api <- "https://pacificdata.org/data/api/3/action/package_search"
q <- paste0(api, "?q=Admin_Boundaries&rows=1000")
res <- jsonlite::fromJSON(q, simplifyVector = FALSE)$result$results

rows <- list()
for (d in res) {
  if (!grepl("^[0-9]{4}_[a-z]+_.*admin_boundaries$", d$name)) next
  lic <- if (is.null(d$license_id)) "" else d$license_id
  for (r in d$resources) {
    fmt <- toupper(if (is.null(r$format)) "" else r$format)
    if (!fmt %in% c("GPKG", "GEOPACKAGE", "GEOJSON")) next
    stem <- sub("\\.[A-Za-z]+$", "", basename(r$url))
    p <- strsplit(stem, "_")[[1]]
    if (length(p) < 5L || !grepl("^[0-9]{4}$", p[1L])) next
    rows[[length(rows) + 1L]] <- data.frame(
      dataset = d$name, title = d$title, license = lic,
      year = p[1L], source = p[2L], iso3 = p[3L],
      level = paste(p[-c(1:3, length(p))], collapse = "_"),
      epsg = p[length(p)],
      kind = if (fmt == "GEOJSON") "geojson" else "gpkg",
      url = r$url, stringsAsFactors = FALSE)
  }
}
cand <- do.call(rbind, rows)
## one resource per country, level and year: GeoPackage first
cand <- cand[order(cand$iso3, cand$level, cand$year, cand$kind != "gpkg"), ]
cand <- cand[!duplicated(cand[c("iso3", "level", "year")]), ]
cand$name <- tolower(sprintf("pdh_%s_%s_%s", cand$iso3, cand$level, cand$year))

## keep only what GDAL opens, and record its layer count and CRS
ok <- logical(nrow(cand))
for (i in seq_len(nrow(cand))) {
  dsn <- paste0("/vsicurl/", cand$url[i])
  lyr <- tryCatch(gdalraster::ogr_ds_layer_names(dsn), error = function(e) NULL)
  ok[i] <- length(lyr) > 0L
  message(sprintf("%-28s %s %s", cand$name[i], if (ok[i]) "ok  " else "FAIL",
                  cand$url[i]))
}
cand <- cand[ok, ]

src <- c(phc = "census", hhl = "household listing")
crs <- paste0("EPSG:", cand$epsg)
note <- sprintf(paste(
  "Pacific Data Hub (SPC) %s %s boundaries for %s, admin level code '%s'",
  "(as in PDH file names), %s in %s."),
  cand$year, src[cand$source], toupper(cand$iso3), cand$level,
  ifelse(cand$kind == "gpkg", "GeoPackage", "GeoJSON"), crs)
proj <- cand$epsg %in% c("3832", "32760")
note[proj] <- paste(note[proj], "Projected, so continuous across 180;",
                    "read in this CRS rather than via lon/lat.")
fji <- !proj & cand$iso3 == "fji"
note[fji] <- paste(note[fji], "Lon/lat, so the Lau group sits at -180 to",
                   "-178: project to a CRS centred on Fiji before mapping.")
note <- paste(note, "Link check skipped: pacificdata.org answers 403 to",
              "GitHub's runners (checked 2026-12-07); the files opened with",
              "GDAL from a desktop.")
## CKAN licence ids are lower case ("cc-by"); the registry uses "CC-BY"
lic <- ifelse(tolower(cand$license) == "cc-by", "CC-BY", cand$license)
reg <- data.frame(
  name = cand$name, url = cand$url, kind = cand$kind, theme = "admin",
  provider = "pdh", crs = crs, license = lic, needs_auth = "",
  linkcheck = "skip", status = "ok", added = format(Sys.Date()), notes = note,
  stringsAsFactors = FALSE)
reg[] <- lapply(reg, function(x) iconv(x, to = "ASCII//TRANSLIT"))
print(reg[c("name", "kind", "crs", "license")], row.names = FALSE)

if ("--write" %in% commandArgs(trailingOnly = TRUE)) {
  path <- "inst/extdata/sds-registry.csv"
  old <- utils::read.csv(path, colClasses = "character")
  new <- reg[!reg$name %in% old$name, ]
  utils::write.table(new, path, append = TRUE, sep = ",", quote = TRUE,
                     row.names = FALSE, col.names = FALSE, eol = "\n")
  message(sprintf("appended %d rows to %s", nrow(new), path))
}
