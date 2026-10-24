# Buffer elements must have a runtime representation

Even an empty buffer cannot declare `type` as its element type. The source
initializer policy rejects comptime-only elements before inspecting or invoking
the initializer.
