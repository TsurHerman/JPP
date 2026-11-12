# Re-exporting a facade respects its public boundary

The package facade and its worker form a cycle. `export using package` forwards
only the facade's selected `visible` name, not the cycle's wider `hidden` name.
