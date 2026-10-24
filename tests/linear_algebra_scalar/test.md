# Complex multiplication does not invent a conversion

The fixed-array adapter can pair different element types, but its multiplication
callback has no Complex64-by-f64 method. This must fail through ordinary method
selection. The caller must construct an explicit complex scalar; binding and
iteration must not introduce an implicit numeric promotion.
