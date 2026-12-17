set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_INCLUDES
    "${CMAKE_SOURCE_DIR}/modules/mod-loom/src")
set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_SOURCES
    "${CMAKE_SOURCE_DIR}/modules/mod-loom/tests/LoomWireTest.cpp"
    "${CMAKE_SOURCE_DIR}/modules/mod-loom/tests/LoomWalletRulesTest.cpp")
set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_SOURCES
    "${CMAKE_SOURCE_DIR}/modules/mod-loom/tests/LoomPerkCatalogTest.cpp")
set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_SOURCES
    "${CMAKE_SOURCE_DIR}/modules/mod-loom/tests/LoomFieldScholarRulesTest.cpp")
set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_SOURCES
    "${CMAKE_SOURCE_DIR}/modules/mod-loom/tests/LoomCheckpointRulesTest.cpp")
set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_SOURCES
    "${CMAKE_SOURCE_DIR}/modules/mod-loom/tests/LoomCheckpointCatalogTest.cpp")
set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_SOURCES
    "${CMAKE_SOURCE_DIR}/modules/mod-loom/tests/LoomCheckpointRequestTest.cpp"
    "${CMAKE_SOURCE_DIR}/modules/mod-loom/tests/LoomTormentRulesTest.cpp")
