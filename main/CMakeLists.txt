if(CONFIG_PASSPORT_GTA_NAV)
    set(passport_sources "gta/main.c" "gta/nav_model.c" "gta/live_protocol.c" "gta/live_ble.c" "gta/bond_store.c" "gta/bond_codec.c" "gta/view_motion.c")
    set(passport_includes "gta")
else()
    set(passport_sources
        "main.c" "demo_navigation.c" "ui_pixel.c" "ui_pixel_math.c"
        "demo_display.c" "demo_button.c" "demo_audio.c" "demo_battery.c"
        "demo_radio.c" "demo_wifi.c" "demo_ble.c" "demo_low_power.c")
    set(passport_includes ".")
endif()
# IDF expands dependencies before Kconfig values are available.
idf_component_register(
    SRCS ${passport_sources}
    INCLUDE_DIRS ${passport_includes}
    REQUIRES bsp bt esp_event esp_hw_support esp_netif esp_timer esp_wifi nvs_flash
)

# HUD and place glyphs are available only for the navigation application.
if(CONFIG_PASSPORT_GTA_NAV)
    target_sources(${COMPONENT_LIB} PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/../assets/fonts/vice_grid_zh_14.c"
        "${CMAKE_CURRENT_LIST_DIR}/../assets/fonts/vice_grid_zh_20.c"
        "${CMAKE_CURRENT_LIST_DIR}/../assets/fonts/vice_grid_place_zh_14.c"
    )
endif()
