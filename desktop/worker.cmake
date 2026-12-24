# Included after the Flutter bundle install rules.
add_executable(vayu-core "${CMAKE_CURRENT_LIST_DIR}/worker.cpp")
target_compile_features(vayu-core PRIVATE cxx_std_17)
install(TARGETS vayu-core RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)
if(WIN32)
  target_link_libraries(vayu-core PRIVATE shell32)
  install(FILES native/libXray.dll native/wintun.dll native/Wintun-LICENSE.txt
          DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)
else()
  target_link_libraries(vayu-core PRIVATE dl)
  install(FILES native/libXray.so DESTINATION "${CMAKE_INSTALL_PREFIX}/lib" COMPONENT Runtime)
endif()
