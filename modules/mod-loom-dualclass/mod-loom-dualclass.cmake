if(NOT MODULE_MOD-LOOM-DUALCLASS STREQUAL "disabled")
    if(NOT MODULE_MOD-LOOM-DUALCLASS STREQUAL "static" OR NOT MODULE_MOD-LOOM STREQUAL "static")
        message(FATAL_ERROR "mod-loom-dualclass requires itself and mod-loom to be linked statically")
    endif()

    target_compile_definitions(modules PRIVATE MOD_LOOM_DUALCLASS)
    set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_INCLUDES
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/src")
    set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_SOURCES
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomDualClassRulesTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomSecondaryTalentPolicyTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomSecondaryCatalogTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomSecondaryPurchasesTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomSecondaryBoardGraphTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomConstellationTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomPairNamesTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomSecondaryPowerRulesTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomSecondaryOwnershipTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomSetOwnershipPlayerTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomSecondaryPurchaseAvailabilityTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomPairStatMaskTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/LoomPairStatAuraTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/tests/duality_projection.cpp")
endif()
