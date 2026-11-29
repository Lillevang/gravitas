for workers in 1 2 4 6 8 10 12 16 20 24; do
  for run in 1 2 3; do
    BODIES=10000 WORKERS=$workers ./bin/gravitas
  done
done
