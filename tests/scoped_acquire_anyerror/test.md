# Acquisition errors stay finite

An acquisition annotated with an open `anyerror` error union is rejected even
when its implementation currently succeeds. The scope's result contract must
retain a finite set of possible acquisition and body errors.
