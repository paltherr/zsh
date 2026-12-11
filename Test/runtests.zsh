#!/bin/zsh -f

emulate zsh
setopt extendedglob

# Run all specified tests, keeping count of which succeeded.
# The reason for this extra layer above the test script is to
# protect from catastrophic failure of an individual test.
# We could probably do that with subshells instead.

# Colors to use for ztst messages. ZTST_failcolor is also used as a
# signal that colors are available generally.
if [[ -z $NO_COLOR && \
    ( -n $ZTST_failcolor || \
    ( -t 1 && \
    ( $TERM == *color* || "$( tput colors 2> /dev/null )" == <8-> ))) ]]; then
  : ${ZTST_failcolor:=red}
  : ${ZTST_warncolor:=yellow}
  : ${ZTST_passcolor:=green}
  typeset -x -m "ZTST_*color"
else
  unset -m "ZTST_*color"
fi

if [[ $ZSH_EXEPATH -ef $ZTST_exe ]]; then
  # Set the module load path to correspond to this build of zsh.
  # This Modules directory should have been created by "make check".
  module_path=( $ZTST_exe:a:h:h/Test/Modules )
fi

# Get the number of processors available to this process, or the best estimate.
get-cpu-count() {
  gcc-nproc() {
    command -v nproc &&
      REPLY=$(nproc)
  }
  gcc-getconf() {
    command -v getconf &&
      REPLY=$(getconf _NPROCESSORS_ONLN || getconf  NPROCESSORS_ONLN)
  }
  gcc-sysctl() {
    command -v sysctl && [[ $OSTYPE = darwin* ]] &&
      REPLY=$(sysctl -n hw.activecpu)
  }
  gcc-python() {
    command -v python3 &&
      REPLY=$(python3 -c \
          'import os; print(getattr(os, "process_cpu_count", os.cpu_count)() or 0)')
  }
  gcc-cpuinfo() {
    [[ -r /proc/cpuinfo ]] &&
      REPLY=${#${(M)${(f)"$(</proc/cpuinfo)"}:#processor*}}
  }
  # Try the "gcc" functions until one succeeds
  local  gcc
  for gcc in gcc-{nproc,getconf,sysctl,python,cpuinfo}; do
    $gcc &>/dev/null && [[ $REPLY = <1-> ]] && return
  done
  1>&2 {
    [[ -n $ZTST_failcolor ]] && print -rnP "%F{$ZTST_warncolor}"
    print "Failed to determine CPU count; defaulting to $(( REPLY=2 ))"
    [[ -n $ZTST_failcolor ]] && print -rnP %f
  }
}

run-test() {
  $ZTST_exe +Z -f $ZTST_srcdir/ztst.zsh $test
  local -i result=$?
  (( result > 128 )) && {
    [[ -n $ZTST_failcolor ]] && print -rnP "%F{$ZTST_failcolor}"
    print -r - "$test: test failed: SIG$signals[result - 127]."
    [[ -n $ZTST_failcolor ]] && print -rnP %f
  }
  return result
}

typeset -a passing=() skipped=() failing=()

add-test-result() {
  case $1 in
    0) passing+=$test;;
    2) skipped+=$test;;
    *) failing+=$test;;
  esac
}

run-tests-sequentially() {
  local test
  for test in $tests; do
    run-test
    add-test-result $?
    print
  done
}

run-tests-in-parallel() {
  # Default to #CPU+1 jobs if no max job count is set.
  (( ZTST_jobs > 0 )) || ZTST_jobs=$(( ${| get-cpu-count } + 1 ))

  # Setup data directory.
  local datadir=$0:h/rundata.tmp
  [[ -d $datadir ]] || mkdir $datadir

  # Setup logging, if requested.
  if (( ZTST_log )); then
    typeset -F SECONDS
    rm -f $datadir/runtests.log
    local -i log_fd && exec {log_fd}>$datadir/runtests.log
    local -a log=(print -u$log_fd -f "%8.3f %s\n" SECONDS)
  fi
  ((log_fd)) && $log "--- <<<"

  # Setup timing output format and parsing pattern
  local TIMEFMT="%J %mU %mS %mE"
  local TIMEPAT="(#b)children (*)ms (*)ms (*)ms"

  # Read run times from previous runs, if any.
  local -A test2real=() test2cpu=()
  [[ -r $datadir/runtimes.zsh ]] && . $datadir/runtimes.zsh

  # Sort tests by increasing real run time and then in reverse listing
  # order. Note that tests are run starting from the end of the array,
  # so slowest first and in listing order if no run time is available.
  local -i ntests=$#tests i
  for ((i=ntests; i; i--)); do
    tests[i]=$(( 1000 * test2real[$tests[i]] + ntests - i))-$tests[i]
  done
  tests=(${${(on)tests}#*-})

  # Setup FIFO for run results.
  rm -f $datadir/runresults.fifo
  mkfifo $datadir/runresults.fifo
  typeset -i fifo_fd && exec {fifo_fd}<>$datadir/runresults.fifo

  # Start up to ZTST_jobs jobs. Each job runs a single test, records
  # the output to a dedicated file, and writes the run result to the
  # result FIFO. Once jobs are started, wait for results in the result
  # FIFO, print the output and record the result, and restart new jobs
  # until there are no more tests left to run.
  local job test match mbegin mend
  local -i jobs=0 next=$#tests result real cpu
  local -a output
  while (( jobs || next )); do
    if (( jobs < ZTST_jobs && next )); then
      # Start a new job
      printf -v job "%03d" ++jobs
    else
      # Read one test result
      read -u$fifo_fd job test result
      ((log_fd)) && $log "$job >>> $test"
      add-test-result $result
      # Print the test output, if the test failed or was skipped
      if (( result )); then
        print -r - "$(<$datadir/output-$job.log)"
        print
      fi
      # Process test timings
      if [[ ${${(f)"$(<$datadir/timing-$job.log)"}[2]} = $~TIMEPAT ]]; then
        (( cpu = match[1] + match[2], real = match[3] ))
        # Save run times only if the test was successful or slower than previously
        if (( !result || real > test2real[$test] )); then
          test2real[$test]=$real
          test2cpu[$test]=$cpu
        fi
      fi
      # If there are no more tests, retire the job
      (( !next )) && { (( --jobs )); continue }
    fi
    # Start next test
    test=$tests[next--]
    ((log_fd)) && $log "$job <<< $test"
    {
      trap - INT   # Re-enable INT trap such that Ctrl-C also ends this process.
      2>$datadir/timing-$job.log time &>$datadir/output-$job.log run-test
      print -u$fifo_fd $job $test $?
    } &
  done

  # Wait for all jobs to finish and close the run result FIFO.
  wait
  exec {fifo_fd}>&-
  rm -f $datadir/runresults.fifo

  # Save run times.
  typeset -p 1 test2cpu test2real >$datadir/runtimes.zsh

  # End logging.
  ((log_fd)) && $log "--- >>>"
  ((log_fd)) && exec {log_fd}>&-

  # Order test scripts alphabetically.
  passing=(${(o)passing})
  skipped=(${(o)skipped})
  failing=(${(o)failing})

  # Write run time data, if requested.
  if (( ZTST_log )); then
    local -i ntests=$#tests i
    for ((i=ntests; i; i--)); do
      tests[i]=$(( 1_000_000 * test2real[$tests[i]] + test2cpu[$tests[i]] ))-$tests[i]
    done
    tests=(${${(On)tests}#*-})
    >$datadir/runtimes.txt {
      printf "%9s %9s %9s   %s\n" "Real [s]" "CPU [s]" "Idle [%]" "Test script"
      for test in $tests; do
        local -F real=$test2real[$test] cpu=$test2cpu[$test]
        printf "%9.3f %9.3f %8.2f%%   %s\n" \
            "real/1000" "cpu/1000" "100*(1-cpu/real)" "$test"
      done
    }
    >$datadir/runtimes.tsv {
      printf "%s\t%s\t%s\n" "Real [ms]" "CPU [ms]" "Test script"
      for test in $tests; do
        printf "%s\t%s\t%s\n" "$test2real[$test]" "$test2cpu[$test]" "$test"
      done
    }
  fi
}

typeset -a tests=(${${(f)ZTST_testlist}#./})
if (( ZTST_jobs )); then
  run-tests-in-parallel
else
  run-tests-sequentially
fi

typeset -a res=(
  "$#passing successful test script${${${#passing}:#1}:+s}"
  "$#failing failure${${${#failing}:#1}:+s}"
  "$#skipped skipped"
)
typeset resln=${(j<, >)res}
typeset rule=${resln//?/\*}
typeset col
[[ -n $ZTST_failcolor ]] &&
if (( $#failing )); then
  col=$ZTST_failcolor
elif (( $#passing )); then
  col=$ZTST_passcolor
else
  col=$ZTST_warncolor
fi

(( $#col )) && print -rnP - "%F{$col}"
print -rl - $rule $resln
(( !ZTST_hide_failing && $#failing )) &&
print -rl - '' "failing test script${${${#failing}:#1}:+s}:" ${(@)failing/#/  }
(( ZTST_show_skipped && $#skipped )) &&
print -rl - '' "skipped test script${${${#skipped}:#1}:+s}:" ${(@)skipped/#/  }
(( ZTST_show_passing && $#passing )) &&
print -rl - '' "passing test script${${${#passing}:#1}:+s}:" ${(@)passing/#/  }
print -rl - $rule
(( $#col )) && print -rnP - %f

return $(( $#failing ? 1 : 0 ))
