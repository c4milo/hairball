// Testbench style code: a class with a constraint, and a task with a `randcase` and an
// assertion.
class packet;
  rand bit       short;
  rand bit [7:0] length;
  rand bit [7:0] payload[];

  constraint c_length {
    if (short) {
      length inside {[1:8]};
    }
    short -> payload.size() == 0;
    foreach (payload[i]) {
      if (i > 0) {
        payload[i] != payload[i-1];
      }
    }
  }

  task automatic send(output bit ok);
    randcase
      3: ok = 1'b1;
      1: begin
        if (short) ok = 1'b0;
      end
    endcase
    assert (length > 0 && ok) else begin
      if (short) $error("a short packet was not sent");
    end
  endtask
endclass
