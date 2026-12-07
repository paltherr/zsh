#!/bin/zsh -f
# The line above is just for convenience.  Normally tests will be run using
# a specified version of zsh.  With dynamic loading, any required libraries
# must already have been installed in that case.
#
# The test file must be provided as an argument.  It may optionally be
# followed by a test name to use in error/log messages instead of the test
# file.  Only one test file is processed each time ztst.zsh is run.  This
# is slower, but much safer in terms of preserving the correct status.  To
# avoid namespace pollution, all functions and parameters declared by the
# script begin with ZTST_.
#
# Options (without arguments) may precede the test file argument; these
# are interpreted as shell options to set.  -x is probably the most useful.

# Produce verbose messages if non-zero.
# If 1, produce reports of tests executed; if 2, also report on progress.
# Defined in such a way that any value from the environment is used.
: ${ZTST_verbose:=0}

# If non-zero, continue the tests even after a test fails.
: ${ZTST_continue:=0}

# We require all options to be reset, not just emulation options.
# Unfortunately, due to the crud which may be in /etc/zshenv this might
# still not be good enough.  Maybe we should trick it somehow.
emulate -R zsh

# By default tests are run in C locale. LANG must be passed to child zsh.
unset -m LC_\*
export LANG=C

# find UTF-8 locale
ZTST_find_UTF8 () {
  setopt multibyte
  local langs=(en_{US,GB}.{UTF-,utf}8 en.UTF-8
               ${(M)$(locale -a 2>/dev/null):#*.(utf8|UTF-8)})
  for LANG in $langs; do
    if [[ é = ? ]]; then
      echo $LANG
      return
    fi
  done
}

# Don't propagate variables that are set by default in the shell.
typeset +x WORDCHARS

# Root directory of the source tree (where file "configure" is located)
ZTST_srcroot=$ZTST_srcdir:a:h

# Root directory of the object tree (where file "config.h" is located)
ZTST_objroot=$ZTST_exe:a:h:h

# Path to the "zsh" binary
ZTST_zsh=$ZTST_objroot/Src/zsh

# Path to the "comptest" script
ZTST_comptest=$ZTST_srcroot/Test/comptest

# Set the module load path to correspond to this build of zsh.
# This Modules directory should have been created by "make check".
module_path=( $ZTST_objroot/Test/Modules )

# Set the function autoload paths to correspond to this build of zsh.
fpath=( $ZTST_srcroot/Functions/*(/)
        $ZTST_srcroot/Completion
        $ZTST_srcroot/Completion/*/*(/) )

# We need to be able to save and restore the options used in the test.
# We use the $options variable of the parameter module for this.
zmodload zsh/parameter

# Note that both the following are regular arrays, since we only use them
# in whole array assignments to/from $options.
# Options set in test code (i.e. by default all standard options)
ZTST_testopts=(${(kv)options})

ZTST_mainargs=("$@")
setopt extendedglob nonomatch
while [[ $1 = [-+]* ]]; do
  set $1
  shift
done
# Don't let "eval"ed continue & break propagate out of ZTST_execchunk.
setopt localloops
# Options set in main script
ZTST_mainopts=(${(kv)options})

# The test file
ZTST_testfile=$1:a
# The test name to use in error/log messages
ZTST_testname=${2:-$1}

# The shell's standard output
exec {ZTST_fd}>&1
# Whether the test had any failure
integer ZTST_testfailed=0

# Report failure.  Note that all output regarding the tests goes to stdout.
# That saves an unpleasant mixture of stdout and stderr to sort out.
ZTST_testfailed() 1>&$ZTST_fd {
  local ln=${${1/#%0}:+$1:}
  print -r - "$ZTST_testname:$ln Test failed: $2"
  if [[ -n $ZTST_message ]]; then
    print -r "Was testing: $ZTST_message"
  fi
  [[ -n $ZTST_failcolor ]] && print -rnP "%F{$ZTST_failcolor}"
  print -rn - "$ZTST_testname:$ln test failed."
  [[ -n $ZTST_failcolor ]] && print -rnP %f
  print
  if [[ -n $ZTST_failmsg ]]; then
    print -r "The following may (or may not) help identifying the cause:
$ZTST_failmsg"
  fi
  ZTST_testfailed=1
  # if called from within ZTST_Test() this will increment ZTST_Test's local
  # ZTST_failures. Otherwise global ZTST_failures will be incremented
  # (but currently its value is not used).
  (( ++ZTST_failures ))
  return 1
}
ZTST_testxpassed() 1>&$ZTST_fd {
  local ln=${${1/#%0}:+$1:}
  print -r - "$ZTST_testname:$ln Test was expected to fail, but passed."
  if [[ -n $ZTST_message ]]; then
    print -r "Was testing: $ZTST_message"
  fi
  [[ -n $ZTST_failcolor ]] && print -rnP "%F{$ZTST_failcolor}"
  print -rn - "$ZTST_testname:$ln test XPassed."
  [[ -n $ZTST_failcolor ]] && print -rnP %f
  print
  if [[ -n $ZTST_failmsg ]]; then
    print -r "The following may (or may not) help identifying the cause:
$ZTST_failmsg"
  fi
  ZTST_testfailed=1
  (( ++ZTST_failures ))
  return 1
}

# Print messages if $ZTST_verbose is non-empty
ZTST_verbose() 1>&$ZTST_fd {
  if [[ ZTST_verbose -ge $1 ]]; then
    print -r - ${*:2}
  fi
}
ZTST_hashmark() 1>&$ZTST_fd {
  if [[ ZTST_verbose -le 0 && -t 1 ]]; then
    print -n - ${(pl:SECONDS::\#::\#\r:)}
  fi
  (( SECONDS > COLUMNS+1 && (SECONDS -= COLUMNS) ))
}

(( ZTST_booted )) || print -r - "$ZTST_testname: starting."

# If the currently running zsh and ztst.zsh aren't the ones found
# under ZTST_objroot and ZTST_srcroot, something is deeply wrong.
if [[ ! $ZTST_zsh -ef $ZSH_EXEPATH ]]; then
  ZTST_testfailed 0 \
      "inconsistent object root: $ZTST_zsh != $ZSH_EXEPATH"
fi
if [[ ! $ZTST_srcroot/Test/ztst.zsh -ef $0 ]]; then
  ZTST_testfailed 0 \
      "inconsistent source root: $ZTST_srcroot/Test/ztst.zsh != $0"
fi

# The test specific run directory
ZTST_rundir=$ZTST_objroot/Test/rundirs.tmp/${${ZTST_testfile##($ZTST_srcroot/Test/|/)}%.ztst}

# Create all temporary files inside the test specific run directory.
TMPPREFIX=$ZTST_rundir/zsh

# Temporary files for redirection inside tests.
ZTST_in=${ZTST_rundir}/ztst.in
# hold the expected output
ZTST_out=${ZTST_rundir}/ztst.out
ZTST_err=${ZTST_rundir}/ztst.err
# hold the actual output from the test
ZTST_tout=${ZTST_rundir}/ztst.tout
ZTST_terr=${ZTST_rundir}/ztst.terr

if [[ ! -r $ZTST_testfile ]]; then
  ZTST_testfailed 0 \
      "can't read test file."
  exit 1
fi

# File descriptor for reading the test file
exec {ZTST_input}<$ZTST_testfile

# The current line read from the test file.
ZTST_curline=''
# The line number of the current line
integer ZTST_curline_ln=0


# File for logging the line number of the code chunk currently being evaluated
ZTST_ln_file=${ZTST_rundir}/ztst.ln
# File descriptor for appending to ZTST_ln_file
(( ZTST_booted )) && exec {ZTST_ln_fd}>$ZTST_ln_file

# Get a new input line.  Don't mangle spaces; set IFS locally to empty.
# We shall skip comments at this level.
ZTST_getline() {
  local IFS=
  while true; do
    read -u $ZTST_input -r ZTST_curline || return 1
    (( ++ZTST_curline_ln ))
    [[ $ZTST_curline == \#* ]] || return 0
  done
}

# The current section being run
ZTST_cursect=''
# The line number of the current section
integer ZTST_cursect_ln=0
# The current section's arguments
ZTST_cursect_args=()

# Get the name of the section.  It may already have been read into
# $curline, or we may have to skip some initial comments to find it.
ZTST_getsect() {
  local match mbegin mend

  while [[ $ZTST_curline != '%'(#b)([[:alnum:]]##)(*) ]]; do
    if [[ ZTST_testfailed -eq 0 && $ZTST_curline != [[:blank:]]# ]]; then
      ZTST_testfailed $ZTST_curline_ln \
          "found bad line:
$ZTST_curline"
    fi
    ZTST_getline || return 1
  done
  ZTST_cursect=${match[1]} && (( ZTST_cursect_ln=ZTST_curline_ln ))
  ZTST_cursect_args=(${(s: :)match[2]})
  # Have the next line ready waiting.
  ZTST_getline
  ZTST_verbose 2 "ZTST_getsect: read section name: $ZTST_cursect"
  return 0
}

# The current code chunk
ZTST_code=''
# The line number of the current code chunk
integer ZTST_code_ln=0

# Read in an indented code chunk for execution
ZTST_getchunk() {
  # Code chunks may be preceded by blank lines.
  while [[ $ZTST_curline = [[:blank:]]# ]]; do
    ZTST_getline || break
  done
  ZTST_code='' && (( ZTST_code_ln=ZTST_curline_ln ))
  while [[ $ZTST_curline = [[:blank:]]##[^[:blank:]]* ]]; do
    ZTST_code="${ZTST_code:+${ZTST_code}
}${ZTST_curline}"
    ZTST_getline || break
  done
  ZTST_verbose 2 "ZTST_getchunk: read code chunk:
$ZTST_code"
  [[ -n $ZTST_code ]]
}

# Read in a piece for redirection.
ZTST_getredir() {
  local char=${ZTST_curline[1]} fn
  ZTST_redir=${ZTST_curline[2,-1]}
  while ZTST_getline; do
    [[ $ZTST_curline[1] = $char ]] || break
    ZTST_redir="${ZTST_redir}
${ZTST_curline[2,-1]}"
  done
  ZTST_verbose 2 "ZTST_getredir: read redir for '$char':
$ZTST_redir"

  case $char in
    ('<') fn=$ZTST_in
    ;;
    ('>') fn=$ZTST_out
    ;;
    ('?') fn=$ZTST_err
    ;;
    (*)  ZTST_testfailed $ZTST_curline_ln "bad redir operator: $char"
    return 1
    ;;
  esac
  if [[ $ZTST_flags = *q* && $char = '<' ]]; then
    # delay substituting output until variables are set
    print -r - "${(e)ZTST_redir}" >>$fn
  else
    print -r - "$ZTST_redir" >>$fn
  fi

  return 0
}

# Execute an indented chunk.  Redirections will already have
# been set up, but we need to handle the options.
ZTST_execchunk() {
  () { # Don't let return, break, and continue propagate out of ZTST_execchunk.
    (( ZTST_ln_fd )) && print -u$ZTST_ln_fd - $ZTST_code_ln
    {
      options=($ZTST_testopts)
      eval "$ZTST_code"
    } always {
      ZTST_status=$?
      # careful... ksh_arrays may be in effect.
      ZTST_testopts=(${(kv)options[*]})
      options=(${ZTST_mainopts[*]})
    }
  }
  ZTST_verbose 2 "ZTST_execchunk: status $ZTST_status"
}

ZTST_attr() {
  if ZTST_getchunk; then
    ZTST_testfailed $ZTST_code_ln \
        "code chunks not allowed in \`attr' section, found:
$ZTST_code"
  fi
}

ZTST_prep() {
  while [[ ZTST_testfailed -eq 0 && -z $ZTST_unimplemented ]] && ZTST_getchunk; do
    ZTST_execchunk >/dev/null
    if (( ZTST_status )); then
      ZTST_testfailed $ZTST_code_ln \
          "non-zero status from preparation code:
$ZTST_code"
    fi
  done
}

ZTST_clean() {
  while ZTST_getchunk; do
    ZTST_execchunk >/dev/null
    [[ -n $ZTST_unimplemented ]] && ZTST_unimplemented=
  done
}

# diff wrapper
ZTST_diff() {
  emulate -L zsh
  setopt extendedglob

  local diff_out
  integer diff_pat diff_ret

  case $1 in
    (p)
    diff_pat=1
    ;;

    (d)
    ;;

    (*)
    print "Bad ZTST_diff code: d for diff, p for pattern match"
    ;;
  esac
  shift

  (( $+functions[ZTST_do_diff] )) ||
  ZTST_do_diff() {
    local MATCH MBEGIN MEND ret
    local -a out cmd

    cmd=( command diff -u )
    [[ $OSTYPE != (aix|solaris)* ]] && cmd+=( -a )

    out=( ${(f)"$( $cmd -- "$@" )"} ) || ret=$?

    # massage + colorize diff
    (( ret )) && {
      local B=${(%):-%B} b=${(%):-%b} f=${(%):-%f}
      local Fr=${(%):-'%F{red}'} Fg=${(%):-'%F{green}'} Fc=${(%):-'%F{cyan}'}

      [[ -n $ZTST_failcolor ]] || B= b= Fr= Fg= Fc= f=

      out[1]=${out[1]/#---*/$B--- expected$b}
      out[2]=${out[2]/#+++*/$B+++ actual$b}

      (( $#B )) && {
	out=( ${(@)out/#(#m)@@*/$Fc$MATCH$f} )
	out=( ${(@)out/#(#m)-*/$Fr$MATCH$f} )
	out=( ${(@)out/#(#m)+*/$Fg$MATCH$f} )
      }
    }

    print -rl - $out
    return ret
  }

  if (( diff_pat )); then
    local -a diff_lines1 diff_lines2
    integer failed i l
    local p

    diff_lines1=("${(f@)$(<$argv[-2])}")
    diff_lines2=("${(f@)$(<$argv[-1])}")
    if (( ${#diff_lines1} != ${#diff_lines2} )); then
      failed=1
      print -r "Pattern match failed, line mismatch (${#diff_lines1}/${#diff_lines2}):"
    else
      for (( i = 1; i <= ${#diff_lines1}; i++ )); do
	if [[ ${diff_lines2[i]} != ${~diff_lines1[i]} ]]; then
	  failed=1
	  print -r "Pattern match failed, line $i:"
	  break
	fi
      done
    fi
    if (( failed )); then
      diff_out=$( ZTST_do_diff \
	<( print -rl - "${(@)diff_lines1}" ) \
	<( print -rl - "${(@)diff_lines2}" )
      )
      diff_ret=1
    fi
  else
    diff_out=$(ZTST_do_diff "$@")
    diff_ret="$?"
  fi

  if [[ "$diff_ret" != "0" ]]; then
    print -r - "$diff_out"
  fi

  return "$diff_ret"
}

ZTST_test() {
  local match mbegin mend found substlines
  local diff_out diff_err
  local ZTST_skip
  integer expected_to_fail ZTST_failures

  while (( ! ZTST_testfailed || ZTST_continue )); do
    rm -f -- $ZTST_in $ZTST_out $ZTST_err
    touch -- $ZTST_in $ZTST_out $ZTST_err
    ZTST_message='' && (( ZTST_message_ln=0 ))
    ZTST_failmsg=''
    found=0
    diff_out=d
    diff_err=d

    ZTST_verbose 2 "ZTST_test: looking for new test"

    while true; do
      ZTST_verbose 2 "ZTST_test: examining line:
$ZTST_curline"
      case $ZTST_curline in
        (%*)
          (( found )) && break
          break 2
          ;;
	([[:space:]]#)
          (( found )) && break
          ZTST_getline || break 2
          continue
          ;;
        ([[:space:]]##[^[:space:]]*)
          ZTST_getchunk
	  if [[ $ZTST_curline == (#b)([-0-9]##)([[:alpha:]]#)(:*)# ]]; then
	    ZTST_xstatus=$match[1]
	    ZTST_flags=$match[2]
	    ZTST_message=${match[3]:+${match[3][2,-1]}}
            (( ZTST_message_ln=ZTST_curline_ln ))
	  else
	    ZTST_testfailed $ZTST_curline_ln \
                "expecting test status at:
$ZTST_curline"
            break 2
	  fi
	  ZTST_getline
	  found=1
	  ;;
        ('<'*)
          ZTST_getredir || break 2
	  found=1
	  ;;
	('*>'*)
	  ZTST_curline=${ZTST_curline[2,-1]}
	  diff_out=p
	  ;&
	('>'*)
          ZTST_getredir || break 2
	  found=1
	  ;;
	('*?'*)
	  ZTST_curline=${ZTST_curline[2,-1]}
	  diff_err=p
	  ;&
	('?'*)
          ZTST_getredir || break 2
	  found=1
	  ;;
        ('F:'*)
          ZTST_failmsg="${ZTST_failmsg:+${ZTST_failmsg}
}  ${ZTST_curline[3,-1]}"
	  ZTST_getline
	  found=1
          ;;
        (*)
          ZTST_testfailed $ZTST_curline_ln \
              "found bad line:
$ZTST_curline"
          break 2
          ;;
      esac
    done

    # If we found some code to execute...
    if [[ -n $ZTST_code ]]; then
      ZTST_hashmark
      ZTST_verbose 1 "Running test: $ZTST_message"
      ZTST_verbose 2 "ZTST_test: expecting status: $ZTST_xstatus"
      ZTST_verbose 2 "Input: $ZTST_in, output: $ZTST_out, error: $ZTST_terr"

      ZTST_execchunk <$ZTST_in >$ZTST_tout 2>$ZTST_terr

      if [[ -n $ZTST_unimplemented ]]; then
        ZTST_testfailed $ZTST_code_ln \
            "ZTST_unimplemented set outside of \`prep' section:
$ZTST_code"
        ZTST_unimplemented=
        if (( ZTST_continue ));then continue; else return 1; fi
      fi

      if [[ -n $ZTST_skip ]]; then
	ZTST_verbose 0 "Test case skipped: $ZTST_skip"
	ZTST_skip=
        continue
      fi

      if [[ $ZTST_flags = *f* ]]; then
        expected_to_fail=1
        ZTST_xfail_diff() { ZTST_diff "$@" > /dev/null }
        ZTST_diff=ZTST_xfail_diff
      else
        expected_to_fail=0
        ZTST_diff=ZTST_diff
      fi

      # First check we got the right status, if specified.
      if [[ $ZTST_xstatus != - && $ZTST_xstatus != $ZTST_status ]]; then
        if (( expected_to_fail )); then
          ZTST_verbose 1 "Test failed, as expected."
          continue
        fi
        ZTST_testfailed $ZTST_message_ln \
            "bad status $ZTST_status, expected $ZTST_xstatus from:
$ZTST_code${$(<$ZTST_terr):+
Error output:
$(<$ZTST_terr)}"
        continue
      fi

      ZTST_verbose 2 "ZTST_test: test produced standard output:
$(<$ZTST_tout)
ZTST_test: and standard error:
$(<$ZTST_terr)"

      # Now check output and error.
      if [[ $ZTST_flags = *q* && -s $ZTST_out ]]; then
	substlines="$(<$ZTST_out)"
	rm -rf -- $ZTST_out
        print -r - "${(e)substlines}" >$ZTST_out
      fi
      if [[ $ZTST_flags != *d* ]] && ! $ZTST_diff $diff_out $ZTST_out $ZTST_tout; then
        if (( expected_to_fail )); then
          ZTST_verbose 1 "Test failed, as expected."
          continue
        fi
        ZTST_testfailed $ZTST_message_ln \
            "output differs from expected as shown above for:
$ZTST_code${$(<$ZTST_terr):+
Error output:
$(<$ZTST_terr)}"
        continue
      fi
      if [[ $ZTST_flags = *q* && -s $ZTST_err ]]; then
	substlines="$(<$ZTST_err)"
	rm -rf -- $ZTST_err
        print -r - "${(e)substlines}" >$ZTST_err
      fi
      if [[ $ZTST_flags != *D* ]] && ! $ZTST_diff $diff_err $ZTST_err $ZTST_terr; then
        if (( expected_to_fail )); then
          ZTST_verbose 1 "Test failed, as expected."
          continue
        fi
	ZTST_testfailed $ZTST_message_ln \
            "error output differs from expected as shown above for:
$ZTST_code"
        continue
      fi
      if (( expected_to_fail )); then
        ZTST_testxpassed $ZTST_message_ln
        continue
      fi
    fi
    ZTST_verbose 1 "Test successful."
  done

  if (( ! ZTST_failures )); then
    ZTST_verbose 2 "ZTST_test: all tests successful"
  elif (( ZTST_continue )); then
    ZTST_verbose 1 "ZTST_test: $ZTST_failures test(s) failed"
  fi

  # Reset messages to keep ZTST_testfailed() output correct.
  ZTST_message='' && (( ZTST_message_ln=0 ))
  ZTST_failmsg=''
}

ZTST_boot_and_run() {
  # Setup the test specific run directory.
  if ! rm -rf -- $ZTST_rundir || ! mkdir -p -- $ZTST_rundir || ! chmod -- go-w $ZTST_rundir; then
    ZTST_testfailed 0 \
        "can't create $ZTST_rundir for exclusive use."
  fi

  # Process test attributes specified on "attr" section.
  integer mutetty=0
  if ZTST_getsect && [[ $ZTST_cursect = attr ]]; then
    local attr
    for attr in $ZTST_cursect_args; do
      case $attr in
        (mutetty)
          mutetty=1
          ;;
        (*)
          ZTST_testfailed $ZTST_cursect_ln \
              "unrecognized attribute for \`attr' section: $attr"
          ;;
      esac
    done
  fi

  (( ZTST_testfailed )) && return 1

  # Run the test, this time for real.
  export ZTST_booted=1
  local testcmd=($ZTST_zsh +Z -f -- $ZTST_srcroot/Test/ztst.zsh "$ZTST_mainargs[@]")
  if ((mutetty)) && zmodload -s zsh/zpty; then
    integer fd1 fd2 && exec {fd1}>&1 {fd2}>&2
    zpty zsh "
        exec 1>&$fd1 2>&$fd2
        ${(@q)testcmd}
        echo \$? >${(q)ZTST_rundir}/ztst-zpty-status.txt
    "
    zpty -r zsh >$ZTST_rundir/ztst-zpty-tty.log
    zpty -d zsh
    integer result=$(<$ZTST_rundir/ztst-zpty-status.txt)
    exec {fd1}>&- {fd2}>&-
  else
    $testcmd
    integer result=$?
  fi

  # Handle exits caused by OS signals.
  if (( result > 128 )); then
    ZTST_testfailed "${$(<$ZTST_ln_file)/*$'\n'}" \
        "caught signal SIG$signals[result - 127]."
    return 1
  fi
  return result
}

# If not yet booted, boot, run, and exit.
(( ZTST_booted )) || { ZTST_boot_and_run; exit $? }

# Unset relative paths inherited from the Makefile.
unset ZTST_srcdir ZTST_exe

# Cd into the test specific run directory and run the test for real.
cd -- $ZTST_rundir

# Remember which sections we've done.
typeset -A ZTST_sects=(attr 0 prep 0 test 0 clean 0)

# Now go through all the different sections until the end.
# prep section may set ZTST_unimplemented, in this case the actual
# tests will be skipped
ZTST_unimplemented=
while ZTST_getsect; do
  if (( $ZTST_sects[$ZTST_cursect] )); then
    ZTST_testfailed $ZTST_cursect_ln \
        "duplicate \`$ZTST_cursect' section not allowed"
    continue
  fi
  ZTST_sects[$ZTST_cursect]=1
  case $ZTST_cursect in
    (attr)
      if (( $ZTST_sects[prep] || $ZTST_sects[test] )); then
        ZTST_testfailed $ZTST_cursect_ln \
            "\`attr' section must come first"
      else
        ZTST_attr
      fi
      ;;
    (prep)
      if (( $ZTST_sects[test] )); then
        ZTST_testfailed $ZTST_cursect_ln \
            "\`prep' section must come before \`test' section"
      else
        ZTST_prep
        [[ -z $ZTST_unimplemented ]] || break
      fi
      ;;
    (test)
      (( ZTST_testfailed )) || ZTST_test
      ;;
    (clean)
      if (( ! $ZTST_sects[test] )); then
        ZTST_testfailed $ZTST_cursect_ln \
            "\`clean' section must come after \`test' section"
      else
        ZTST_clean
      fi
      ;;
    *)
      ZTST_testfailed $ZTST_cursect_ln \
          "bad section name: $ZTST_cursect"
      ;;
  esac
done

if (( ZTST_testfailed )); then
  exit 1
elif [[ -n $ZTST_unimplemented ]]; then
  print -r - "$ZTST_testname: skipped ($ZTST_unimplemented)"
  exit 2
else
  print -r - "$ZTST_testname: all tests successful."
fi
