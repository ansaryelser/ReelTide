# media_kit_video looks for these SDKs under the top-level build directory.
# Fetch at configure time so first launch works without a runtime installer.
if(NOT CMAKE_VS_PLATFORM_NAME STREQUAL "x64")
  message(FATAL_ERROR "The bundled Windows playback libraries require x64.")
endif()

function(prepare_player_sdk directory url digest)
  get_filename_component(filename "${url}" NAME)
  set(archive "${CMAKE_BINARY_DIR}/${filename}")
  set(actual "")
  if(EXISTS "${archive}")
    file(SHA256 "${archive}" actual)
  endif()
  if(NOT actual STREQUAL digest)
    foreach(attempt RANGE 1 3)
      message(STATUS "Downloading ${filename} (${attempt}/3)")
      file(DOWNLOAD "${url}" "${archive}.part" TLS_VERIFY ON
        TIMEOUT 240 INACTIVITY_TIMEOUT 45 STATUS status)
      list(GET status 0 code)
      if(code EQUAL 0)
        file(SHA256 "${archive}.part" actual)
        if(NOT actual STREQUAL digest)
          message(FATAL_ERROR "SHA-256 mismatch for ${filename}")
        endif()
        file(RENAME "${archive}.part" "${archive}")
        break()
      endif()
    endforeach()
    if(NOT code EQUAL 0)
      message(FATAL_ERROR "Failed to download ${filename}: ${status}")
    endif()
  endif()

  # Refresh from the verified archive even when an old build populated the
  # directory. In particular, do not reuse a different libmpv in the cache.
  file(MAKE_DIRECTORY "${CMAKE_BINARY_DIR}/${directory}")
  execute_process(COMMAND "${CMAKE_COMMAND}" -E tar xf "${archive}"
    WORKING_DIRECTORY "${CMAKE_BINARY_DIR}/${directory}" RESULT_VARIABLE result)
  if(NOT result EQUAL 0)
    message(FATAL_ERROR "Could not extract ${filename}")
  endif()
endfunction()

prepare_player_sdk(libmpv
  "https://github.com/immuch360/libmpv-builds/releases/download/libmpv-windows-20261113-2/mpv-dev-x86_64-20261113-git-0b7ed67.7z"
  "c774ffc6b8891e3891cfc62550c9553e402881311ee44751f06691e5b869aeaf")
prepare_player_sdk(ANGLE
  "https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/download/v1.0.1/ANGLE.7z"
  "cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a")

# The Windows plugin includes <client.h> and <render.h> without the mpv prefix.
foreach(header client.h render.h render_gl.h stream_cb.h)
  configure_file("${CMAKE_BINARY_DIR}/libmpv/include/mpv/${header}"
    "${CMAKE_BINARY_DIR}/libmpv/include/${header}" COPYONLY)
endforeach()
set(MEDIA_KIT_LIBS_AVAILABLE ON)

function(install_player_runtime destination)
  # The D3D backend uses the shader compiler supplied by Windows 10/11.
  install(FILES
    "${CMAKE_BINARY_DIR}/libmpv/libmpv-2.dll"
    "${CMAKE_BINARY_DIR}/ANGLE/libEGL.dll"
    "${CMAKE_BINARY_DIR}/ANGLE/libGLESv2.dll"
    "${CMAKE_BINARY_DIR}/ANGLE/zlib.dll"
    DESTINATION "${destination}" COMPONENT Runtime)
  install(FILES "${CMAKE_BINARY_DIR}/libmpv/BUILDINFO.txt"
    DESTINATION "${destination}/licenses/libmpv" COMPONENT Runtime)
  install(DIRECTORY "${CMAKE_BINARY_DIR}/libmpv/licenses/"
    DESTINATION "${destination}/licenses/libmpv" COMPONENT Runtime)
  install(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/licenses/"
    DESTINATION "${destination}/licenses" COMPONENT Runtime)
endfunction()
