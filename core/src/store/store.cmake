# Slice 4: the SQLite store, the ledger and the period engine (src/store, tests/store).
# Included at the end of core/CMakeLists.txt. SQLite: CHOBO_THIRD_PARTY_DIR/sqlite/sqlite3.c (pinned, THIRD_PARTY.md).
set(_sqlite "${CHOBO_THIRD_PARTY_DIR}/sqlite")
if(EXISTS "${_sqlite}/sqlite3.c")
  add_library(chobo_sqlite STATIC "${_sqlite}/sqlite3.c")
  set_source_files_properties("${_sqlite}/sqlite3.c" PROPERTIES LANGUAGE C)
  target_include_directories(chobo_sqlite SYSTEM PUBLIC "${_sqlite}")
  # No extension loading (no dlopen), no deprecated APIs, strict quoting; threads only through our own handles.
  target_compile_definitions(chobo_sqlite PRIVATE
    SQLITE_DQS=0 SQLITE_THREADSAFE=1 SQLITE_DEFAULT_MEMSTATUS=0 SQLITE_OMIT_LOAD_EXTENSION SQLITE_OMIT_DEPRECATED
    SQLITE_OMIT_SHARED_CACHE SQLITE_LIKE_DOESNT_MATCH_BLOBS SQLITE_DEFAULT_FOREIGN_KEYS=1 SQLITE_USE_ALLOCA)
  target_compile_options(chobo_sqlite PRIVATE -w)
  set_target_properties(chobo_sqlite PROPERTIES C_VISIBILITY_PRESET hidden POSITION_INDEPENDENT_CODE ON)
  find_package(Threads REQUIRED)
  target_link_libraries(chobo_sqlite PUBLIC Threads::Threads ${CMAKE_DL_LIBS} m)

  target_sources(chobo_core PRIVATE
    src/store/db.cpp src/store/text.cpp src/store/money.cpp src/store/schema.cpp src/store/json_out.cpp
    src/store/csv.cpp src/store/ledger.cpp src/store/period.cpp src/store/store_abi.cpp src/store/backup.cpp src/store/sheet.cpp
    src/store/classifier.cpp src/store/categories.cpp src/store/allocate.cpp src/store/item_suspects.cpp src/store/calc.cpp
    src/store/artifacts.cpp src/store/query.cpp src/store/mask.cpp src/store/duplicates.cpp)
  target_link_libraries(chobo_core PRIVATE chobo_sqlite)
  set(CHOBO_HAVE_STORE ON)
else()
  message(WARNING "SQLite amalgamation not found in ${_sqlite}: the store calls return CHOBO_ERR_UNIMPLEMENTED")
  target_sources(chobo_core PRIVATE src/store/store_abi_stub.cpp)
  set(CHOBO_HAVE_STORE OFF)
endif()

if(CHOBO_BUILD_TESTS AND CHOBO_HAVE_STORE)
  set(CHOBO_HOUSEHOLD_FIXTURES "$ENV{HOME}/chobo-jev/household-fixtures" CACHE PATH "generated household year fixtures (tests skip without them)")
  set(CHOBO_HOUSEHOLD_TINY "${CMAKE_CURRENT_SOURCE_DIR}/../jev/tests/fixtures/household-tiny.json" CACHE FILEPATH "hand-written household fixture")
  add_executable(chobo_store_tests tests/store/test_store.cpp tests/store/fixture_util.cpp)
  target_link_libraries(chobo_store_tests PRIVATE chobo_core chobo_sqlite chobo_doctest_main chobo_build_id)
  add_dependencies(chobo_store_tests chobo_build_id_gen)
  target_include_directories(chobo_store_tests PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
  add_test(NAME store_unit COMMAND chobo_store_tests)
  set_tests_properties(store_unit PROPERTIES ENVIRONMENT
    "CHOBO_HOUSEHOLD_TINY=${CHOBO_HOUSEHOLD_TINY};CHOBO_HOUSEHOLD_FIXTURES=${CHOBO_HOUSEHOLD_FIXTURES};CHOBO_STORE_TMP=${CMAKE_CURRENT_BINARY_DIR}/store-tmp")

  # replays the tiny and the five generated fixtures through the C ABI; prints counts and timings
  add_executable(chobo_household tests/store/household_runner.cpp tests/store/fixture_util.cpp)
  target_link_libraries(chobo_household PRIVATE chobo_core chobo_sqlite)
  target_include_directories(chobo_household PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
  set(CHOBO_HOUSEHOLD_FIXTURES_V2 "$ENV{HOME}/chobo-jev/household-fixtures-v2" CACHE PATH "generated v2 household fixtures (categories, rules)")
  set(CHOBO_HOUSEHOLD_TINY_V2 "${CMAKE_CURRENT_SOURCE_DIR}/../jev/tests/fixtures/household-tiny-v2.json" CACHE FILEPATH "hand-written v2 fixture")
  add_test(NAME household_fixtures_v2 COMMAND chobo_household --tiny "${CHOBO_HOUSEHOLD_TINY_V2}" --dir "${CHOBO_HOUSEHOLD_FIXTURES_V2}"
           --tmp "${CMAKE_CURRENT_BINARY_DIR}/store-tmp-v2")
  add_test(NAME household_fixtures COMMAND chobo_household --tiny "${CHOBO_HOUSEHOLD_TINY}" --dir "${CHOBO_HOUSEHOLD_FIXTURES}"
           --tmp "${CMAKE_CURRENT_BINARY_DIR}/store-tmp")
endif()
