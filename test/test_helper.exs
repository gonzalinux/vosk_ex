# Benchmarks are slow and excluded by default. Run them with: mix test --only benchmark
ExUnit.start(exclude: [:benchmark])

# Log level is configured during NIF load from application config
# Default is -1 (silent), so no additional setup needed for tests
