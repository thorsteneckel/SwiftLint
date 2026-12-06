# GENERATED FILE. DO NOT EDIT!

"""Generated test targets for SwiftLint rules."""

load(":test_macros.bzl", "generated_test_shard")

GENERATED_TEST_TARGETS = [
    "//Tests:GeneratedTests_01",
    "//Tests:GeneratedTests_02",
    "//Tests:GeneratedTests_03",
    "//Tests:GeneratedTests_04",
    "//Tests:GeneratedTests_05",
    "//Tests:GeneratedTests_06",
    "//Tests:GeneratedTests_07",
    "//Tests:GeneratedTests_08",
    "//Tests:GeneratedTests_09",
    "//Tests:GeneratedTests_10",
    "//Tests:GeneratedTests_11",
    "//Tests:GeneratedTests_12",
    "//Tests:GeneratedTests_13",
    "//Tests:GeneratedTests_14",
    "//Tests:GeneratedTests_15",
    "//Tests:GeneratedTests_16",
    "//Tests:GeneratedTests_17",
    "//Tests:GeneratedTests_18",
    "//Tests:GeneratedTests_19",
    "//Tests:GeneratedTests_20",
    "//Tests:GeneratedTests_21",
    "//Tests:GeneratedTests_22",
    "//Tests:GeneratedTests_23",
    "//Tests:GeneratedTests_24",
    "//Tests:GeneratedTests_25",
    "//Tests:GeneratedTests_26",
    "//Tests:GeneratedTests_27",
    "//Tests:GeneratedTests_28",
    "//Tests:GeneratedTests_29",
    "//Tests:GeneratedTests_30",
    "//Tests:GeneratedTests_31",
    "//Tests:GeneratedTests_32"
]

def generated_tests():
    """Creates all generated test targets for SwiftLint rules."""
    generated_test_shard("01")
    generated_test_shard("02")
    generated_test_shard("03")
    generated_test_shard("04")
    generated_test_shard("05")
    generated_test_shard("06")
    generated_test_shard("07")
    generated_test_shard("08")
    generated_test_shard("09")
    generated_test_shard("10")
    generated_test_shard("11")
    generated_test_shard("12")
    generated_test_shard("13")
    generated_test_shard("14")
    generated_test_shard("15")
    generated_test_shard("16")
    generated_test_shard("17")
    generated_test_shard("18")
    generated_test_shard("19")
    generated_test_shard("20")
    generated_test_shard("21")
    generated_test_shard("22")
    generated_test_shard("23")
    generated_test_shard("24")
    generated_test_shard("25")
    generated_test_shard("26")
    generated_test_shard("27")
    generated_test_shard("28")
    generated_test_shard("29")
    generated_test_shard("30")
    generated_test_shard("31")
    generated_test_shard("32")

    native.test_suite(
        name = "GeneratedTests",
        tests = GENERATED_TEST_TARGETS,
        visibility = ["//visibility:public"],
    )
