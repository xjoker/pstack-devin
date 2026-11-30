# Prints the Devin SessionStart output: one JSON object whose additionalContext
# is the input file's text without its trailing newline. Run after json.awk.
{ out = out (NR > 1 ? "\\n" : "") esc($0) }

END { print "{\"hookSpecificOutput\":{\"hookEventName\":\"SessionStart\",\"additionalContext\":\"" out "\"}}" }
