# Re-exporting imports keeps private names private

`export using provider` exposes `visible`, but does not export its private
`helper`. Calling that helper from a consumer is an undeclared-word error.
