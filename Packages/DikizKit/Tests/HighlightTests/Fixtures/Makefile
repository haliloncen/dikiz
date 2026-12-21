CC ?= clang
OBJS = main.o util.o

all: app

app: $(OBJS)
	$(CC) -o $@ $^

%.o: %.c
	$(CC) -c $<

.PHONY: clean
clean:
	rm -f app $(OBJS)
