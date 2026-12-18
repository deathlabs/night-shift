/^<!-- TOTAL SAVINGS -->$/ {
  while ((getline line < tables) > 0 && line != "<!-- DASHBOARD -->") print line
  if (line != "<!-- DASHBOARD -->") exit 1
  summary++
  next
}
/^<!-- DASHBOARD -->$/ {
  while ((getline line < tables) > 0) print line
  inserted++
  next
}
{ print }
END { if (summary != 1 || inserted != 1) exit 1 }
