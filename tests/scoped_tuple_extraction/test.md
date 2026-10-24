# Tuple helpers cannot unpack a borrow

The ordinary `Base.Tuple.tail` helper cannot treat a branded resource as its
backing-field pack. Borrow opacity applies at library pack operations as well
as direct source projections and splats.
