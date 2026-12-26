# Utility functions for test scripts

# Removes leading indentation and trailing backslashes from a multi-line
# string literal and assigns REPLY with the result.  The following call
#
#   text=${| dedent-text '
#     line A
#       line B
#     \
#     line Z
#   '}
#
# produces the following result:
#
#   text=$'line A\nLine B\n\nline Z'
#
# Trailing backslashes are required on empty and whitespace only lines to
# prevent "ztst.zsh" from interepring them as code chunk delimiters.
#
# The last line of the result is NOT terminated by a newline.  The newline
# is omitted to avoid undesired duplicate newlines when the result is
# passed to a "print" command or inlined in another multi-line literal.
#
# $0 <indented-multi-line-string-literal>
dedent-text() {
  local lines=( "${(@f)${(*)${1#$'\n'}%$'\n' #}}" )
  local indentation=${lines[1]%%[^ ]*}
  REPLY=${(F)"${(@)${(@)lines#$indentation}%\\}"}
}

# Removes leading indentation and trailing backslashes from a multi-line
# string literal (see "dedent-text") and writes the result into the
# specifed file.
#
# $0 <file-name> <indented-multi-line-string-literal>
dedent-text-to-file() {
  local REPLY
  dedent-text "$2"
  print -r - $REPLY >"$1"
}
