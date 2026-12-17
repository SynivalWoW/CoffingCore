if(NOT MODULE_MOD-LOOM-PARAGON STREQUAL "disabled")
    if(NOT MODULE_MOD-LOOM-PARAGON STREQUAL "static" OR NOT MODULE_MOD-LOOM STREQUAL "static")
        message(FATAL_ERROR "mod-loom-paragon requires itself and mod-loom to be linked statically")
    endif()

    target_include_directories(modules PRIVATE
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-dualclass/src")

    set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_INCLUDES
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-paragon/src")
    set_property(GLOBAL APPEND PROPERTY ACORE_MODULE_TEST_SOURCES
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-paragon/tests/LoomParagonGraphTest.cpp"
        "${CMAKE_SOURCE_DIR}/modules/mod-loom-paragon/tests/LoomSecondaryProgressTest.cpp")
endif()
