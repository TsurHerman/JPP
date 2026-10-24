# Body errors stay finite

An otherwise valid scope rejects a body whose declared result is an open
`anyerror` error union. Infallible acquisition does not relax the finite-error
contract for the consumer.
