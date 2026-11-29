/^## Licence and third-party materials$/ {
    section = 1
    print "# Tubi Desk licence and third-party notices"
    next
}

section && /^## / { exit }
section {
    print
    if (NF) has_body = 1
}

END { exit !has_body }
