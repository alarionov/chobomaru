# The core must never open a network connection: fail if the built library references
# socket-level symbols. Invoked as: cmake -DLIB=<libchobo.so> -P check_no_network.cmake
execute_process(COMMAND nm -D --undefined-only "${LIB}" OUTPUT_VARIABLE syms RESULT_VARIABLE rc)
if(NOT rc EQUAL 0)
  message(FATAL_ERROR "nm failed on ${LIB}")
endif()
foreach(s connect getaddrinfo gethostbyname socket bind listen accept sendto recvfrom)
  if(syms MATCHES "[ \t]U[ \t]+${s}(@|\n)")
    message(FATAL_ERROR "network symbol '${s}' referenced by ${LIB}")
  endif()
endforeach()
message(STATUS "no network symbols in ${LIB}")
