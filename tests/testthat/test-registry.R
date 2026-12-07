test_that("registry is well formed", {
  reg <- sds:::.registry()
  expect_true(nrow(reg) > 0)
  expect_false(anyDuplicated(reg$name) > 0)
  expect_true(all(nzchar(reg$name)))
  expect_true(all(nzchar(reg$url)))
  expect_false(any(grepl("^\\s|\\s$", reg$url)))

  bad <- setdiff(unique(reg$kind), sds:::.sds_kinds)
  expect_true(length(bad) == 0,
              info = sprintf("unknown kind(s): %s",
                             paste(sprintf("<%s>", bad), collapse = ", ")))
  expect_true(all(reg$status %in% c("ok", "deprecated", "dead")))
  expect_true(all(reg$linkcheck %in% c("", "skip")))
  ## wmts rows carry their own complete connection string
  expect_true(all(grepl("^WMTS:", reg$url[reg$kind == "wmts"])))
  ## url-kinds carry a scheme and no pre-applied vsi prefix
  urlkinds <- reg$kind %in% c("cog", "vrt_url", "parquet", "geojson", "zip_vector", "zarr",
                              "icechunk")
  expect_true(all(grepl("^https?://", reg$url[urlkinds])))
  expect_false(any(grepl("^/vsi", reg$url)))
  ## payload files exist
  filekinds <- reg$kind %in% c("xml_file", "vrt_file")
  paths <- vapply(reg$url[filekinds],
                  function(f) system.file("sources", f, package = "sds"),
                  character(1))
  expect_true(all(nzchar(paths)))
})

test_that("dsn() dresses by kind", {
  expect_identical(
    dsn("gebco25"),
    "/vsicurl/https://data.source.coop/ausantarctic/gebco/GEBCO_2025.tif"
  )
  expect_identical(
    dsn("cop30"),
    "/vsicurl/https://opentopography.s3.sdsc.edu/raster/COP30/COP30_hh.vrt"
  )
  expect_match(dsn("addrock"), "^/vsizip//vsicurl/https://")
  expect_match(dsn("esri_world_imagery"), "^WMTS:")
  expect_match(dsn("wms_openstreetmap_tms"), "^<GDAL_WMS>")
  expect_match(dsn("mapterhorn_elevation"), "^<VRTDataset")
})

test_that("dsn() is vectorized and errors helpfully", {
  out <- dsn(c("gebco25", "cop30"))
  expect_length(out, 2L)
  expect_error(dsn("gebc"), "Did you mean")
  expect_error(dsn("nope_not_a_source"), "dsn_list")
})

test_that("status is honored", {
  expect_warning(dsn("cgaz_zip"), "deprecated")
})

test_that("dsn_list filters", {
  expect_true(all(dsn_list(theme = "bathymetry")$theme == "bathymetry"))
  expect_true(all(dsn_list(kind = "wmts")$kind == "wmts"))
  expect_true(nrow(dsn_list("antarctic")) >= 2)
})

test_that("shims match legacy strings", {
  ## equivalence with the pre-registry API, taken verbatim from sds 0.0.1.9015
  legacy_gebco25 <- "/vsicurl/https://data.source.coop/ausantarctic/gebco/GEBCO_2025.tif"
  legacy_cop30 <- "/vsicurl/https://opentopography.s3.sdsc.edu/raster/COP30/COP30_hh.vrt"
  legacy_tasdem <- "/vsicurl/https://s3.us-west-2.amazonaws.com/us-west-2.opendata.source.coop/alexgleith/tasmania-dem-2m/Tasmania_Statewide_2m_DEM_14-08-2021.tif"
  expect_identical(dsn("gebco25"), legacy_gebco25)
  expect_identical(dsn("cop30"), legacy_cop30)
  expect_identical(dsn("tasmania_dem_2m"), legacy_tasdem)
})


test_that("legacy functions are registry shims (no second source of truth)", {
  ## constant functions must agree with the registry, by construction
  expect_identical(gebco(), dsn("gebco26"))
  expect_identical(gebco26(),
    "/vsicurl/https://data.source.coop/ausantarctic/gebco/GEBCO_2026.tif")
  expect_identical(gebco25(vsi = FALSE),
    "https://data.source.coop/ausantarctic/gebco/GEBCO_2025.tif")
  expect_match(gebco21(), "^/vsicurl/https://data.aad.gov.au/eds/api/")
  expect_identical(cop30(), dsn("cop30"))
  expect_identical(usgs_seamless(vsicurl = FALSE),
    "https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/1/TIFF/USGS_Seamless_DEM_1.vrt")
  expect_identical(tas_dem(), dsn("tasmania_dem_2m"))
  expect_identical(rema(), dsn("rema_v2"))
  expect_identical(CGAZ(), dsn("cgaz"))
  expect_identical(addrock(), dsn("addrock"))
  expect_identical(gadm(), dsn("gadm"))
  expect_identical(list_parcel_shp(), dsn("list_parcel_shp"))
})

test_that("ibcso chart spelling regression (IBSCO typo)", {
  expect_match(ibcso(chart = TRUE), "IBCSO_v2_digital_chart", fixed = TRUE)
  expect_no_match(ibcso(chart = TRUE), "IBSCO", fixed = TRUE)
})

test_that("payload shims return recipes, not URLs", {
  expect_match(wms_openstreetmap_tms(), "^<GDAL_WMS>")
  expect_match(wms_ESA_worldcover_2020_tms(), "WORLDCOVER_2020_MAP", fixed = TRUE)
  expect_match(mapterhorn_elevation(), "^<VRTDataset")
  ## mapbox templates keep their token slot and are not registry rows
  expect_match(wms_mapbox_satellite(), "access_token=%s", fixed = TRUE)
})

test_that("status is enforced through the shims", {
  expect_error(dea_250m_dem(), "superseded")
  expect_warning(CGAZ(old = TRUE), "deprecated")
})

test_that("WMTS and TMS fixes: Esri canvas layer names, WA as TMS", {
  expect_match(dsn("esri_dark_gray"), "layer=Canvas_World_Dark_Gray_Base$")
  expect_match(dsn("esri_light_gray"), "layer=Canvas_World_Light_Gray_Base$")
  wa <- dsn("wa_gsd_basemap")
  expect_match(wa, "^<GDAL_WMS>")
  expect_match(wa, "<Projection>EPSG:7844</Projection>", fixed = TRUE)
})

test_that("the fixed sources open with GDAL", {
  skip_on_cran()
  skip_if_offline("services.arcgisonline.com")
  skip_if_not_installed("gdalraster")
  ## GDAL builds without libcurl (e.g. the CRAN macOS binaries, whose GDAL
  ## recipe has no curl) have no WMS or WMTS driver and cannot read these
  drv <- gdalraster::gdal_formats()$short_name
  skip_if_not(all(c("WMS", "WMTS") %in% drv),
              "GDAL build has no WMS/WMTS drivers (no libcurl)")
  for (n in c("esri_dark_gray", "esri_light_gray", "wa_gsd_basemap")) {
    ## report which source failed to open, with GDAL's message
    ds <- tryCatch(methods::new(gdalraster::GDALRaster, dsn(n)),
                   error = function(e) conditionMessage(e))
    if (is.character(ds)) {
      fail(sprintf("%s did not open with GDAL %s: %s", n,
                   gdalraster::gdal_version()[1L], ds))
      next
    }
    expect_equal(ds$getRasterCount(), 4L, label = n)
    ds$close()
  }
})

test_that("Pacific sources: DEP, ERA5 Zarr and Marine Regions", {
  ## zarr rows dress with the driver prefix, a bare vsicurl root is not
  ## identified as Zarr
  expect_identical(
    dsn("era5_arco"),
    "ZARR:\"/vsicurl/https://storage.googleapis.com/gcp-public-data-arco-era5/ar/full_37-1h-0p25deg-chunk-1.zarr-v3\""
  )
  expect_match(dsn("dep_grid"), "^/vsicurl/https://dep-public-data\\.s3\\.")
  expect_match(dsn("dep_coastlines"), "\\.gpkg$")
  expect_true(all(dsn_list(provider = "dep")$license == "CC-BY-4.0"))
  ## Marine Regions layer rows name one WFS layer each
  mr <- dsn_list(provider = "marineregions")
  lyr <- mr$name != "marineregions_wfs"
  expect_true(all(grepl("^WFS:https://geo\\.vliz\\.be/", mr$url)))
  expect_true(all(grepl("TYPENAME=MarineRegions:", mr$url[lyr])))
})

test_that("icechunk rows dress for the GDAL Icechunk driver", {
  ic <- dsn_list(kind = "icechunk")
  expect_true(nrow(ic) >= 1L)
  expect_true(all(grepl("\\.icechunk$", ic$url)))
  expect_identical(
    dsn("dynamical_gfs_forecast"),
    "ICECHUNK:/vsicurl/https://dynamical-noaa-gfs.s3.us-west-2.amazonaws.com/noaa-gfs-forecast/v0.2.7.icechunk"
  )
})

test_that("Pacific Data Hub boundary rows", {
  pdh <- dsn_list(provider = "pdh")
  expect_true(nrow(pdh) >= 50L)
  expect_true(all(pdh$kind == "geojson"))
  expect_true(all(grepl("^pdh_[a-z]{3}_[a-z0-9_]+_[0-9]{4}$", pdh$name)))
  ## the CRS column matches the EPSG code in each file name
  epsg <- sub(".*_([0-9]+)\\.geojson$", "EPSG:\\1", pdh$url)
  expect_identical(pdh$crs, epsg)
  expect_match(dsn("pdh_kir_vid_2018"), "^/vsicurl/https://pacificdata\\.org/")
})
