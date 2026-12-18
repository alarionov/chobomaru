# Embed a data file as a C++ byte array. Invoked as a script:
#   cmake -DIN=<file> -DOUT=<file.cpp> -DSYM=<symbol> -P embed.cmake
file(READ "${IN}" hex HEX)
string(LENGTH "${hex}" n)
math(EXPR len "${n} / 2")
string(REGEX REPLACE "([0-9a-f][0-9a-f])" "0x\\1," body "${hex}")
string(REGEX REPLACE "((0x[0-9a-f][0-9a-f],){32})" "\\1\n" body "${body}")
file(WRITE "${OUT}.tmp"
"// generated from ${IN} by cmake/embed.cmake; do not edit\n#include <cstddef>\n"
"extern const unsigned char ${SYM}[];\nextern const std::size_t ${SYM}_len;\n"
"const unsigned char ${SYM}[] = {\n${body}0x00};\nconst std::size_t ${SYM}_len = ${len};\n")
file(COPY_FILE "${OUT}.tmp" "${OUT}" ONLY_IF_DIFFERENT)
file(REMOVE "${OUT}.tmp")
