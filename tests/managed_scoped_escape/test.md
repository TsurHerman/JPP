# Managed acquisition does not erase a scoped region

Even when a scope's acquired owner is managed, its consumer receives a scoped
borrow. Returning that borrow remains invalid. Shared ownership does not turn
an explicitly bounded resource lease into a freely escaping view.
