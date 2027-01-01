"""Jira delivery must be serial and keep AMQP heartbeats alive during long writes."""
from threading import Event
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock, patch

from syntrace_ai.workers import ai_consumer as ai


class ConsumerDeliveryTests(TestCase):
    def setUp(self):
        self.connection = Mock()
        self.channel = self.connection.channel.return_value
        self.events = []
        self.channel.basic_ack.side_effect = lambda tag: self.events.append(("ack", tag))
        self.channel.basic_publish.side_effect = lambda exchange, key, body, **kw: self.events.append(("park", body))
        self.processor = Mock(historical=True)
        self.consumer = ai.Consumer(self.processor, ai.Settings())
        self.addCleanup(self.consumer._executor.shutdown)
        self.props = SimpleNamespace(correlation_id="run-1", headers={}, message_id="event",
                                     content_type="application/json")

    def consume(self, count=1):
        self.channel.consume.return_value = [
            (SimpleNamespace(delivery_tag=n), self.props, str(n).encode())
            for n in range(1, count + 1)]
        with patch.object(ai, "connect", return_value=self.connection):
            self.consumer.run_once()
        self.channel.basic_qos.assert_called_once_with(prefetch_count=1)

    def test_slow_write_pumps_nonblocking_io_then_confirms_in_order(self):
        released = Event()

        def write(body, correlation):
            self.events.append(("start", body, correlation))
            if body == b"1" and not released.wait(timeout=5):
                raise RuntimeError("Heartbeat loop stalled")
            self.events.append(("written", body))
            return ai.Decision("ack")

        def pump(time_limit):
            self.assertEqual(time_limit, 0)
            if not released.is_set():
                self.channel.basic_ack.assert_not_called()
                released.set()

        self.processor.process.side_effect = write
        self.connection.process_data_events.side_effect = pump
        self.consume(2)
        self.assertTrue(released.is_set())
        self.assertEqual(self.events, [
            ("start", b"1", "run-1"), ("written", b"1"), ("ack", 1),
            ("start", b"2", "run-1"), ("written", b"2"), ("ack", 2)])

    def test_fast_write_needs_no_blocking_io_cycle(self):
        self.processor.process.return_value = ai.Decision("ack")
        self.consume()
        self.assertEqual(self.events, [("ack", 1)])
        for invocation in self.connection.process_data_events.call_args_list:
            self.assertEqual(invocation.kwargs["time_limit"], 0)

    def test_exception_parks_before_ack(self):
        self.processor.process.side_effect = RuntimeError("write failed")
        self.consume()
        self.assertEqual(self.events, [("park", b"1"), ("ack", 1)])
        self.channel.confirm_delivery.assert_called_once()
        sent = self.channel.basic_publish.call_args
        self.assertTrue(sent.kwargs["mandatory"])
        self.assertEqual(sent.kwargs["properties"].delivery_mode, 2)
        self.assertEqual(sent.kwargs["properties"].correlation_id, "run-1")

    def test_publish_failure_leaves_original_unacknowledged(self):
        self.processor.process.return_value = ai.Decision("retry", "transient")
        self.channel.basic_publish.side_effect = RuntimeError("no broker confirmation")
        with self.assertRaisesRegex(RuntimeError, "no broker confirmation"):
            self.consume()
        self.channel.basic_ack.assert_not_called()
        self.connection.close.assert_called_once()
