#include <stdint.h>

/* A store waits until the previous byte has been sent, so there is no status
   register to poll. Loads from this address raise an access fault. */
#define UART_TX (*(volatile uint8_t *)0x10000000u)

#define LIMIT 1000

static uint8_t composite[LIMIT];

static void print(const char *text)
{
    while(*text) {
        if(*text == '\n') UART_TX = '\r';
        UART_TX = (uint8_t)*text++;
    }
}

static void print_number(uint32_t value)
{
    char digits[11];
    int i = 10;

    digits[i] = 0;
    do digits[--i] = (char)('0' + value % 10); while(value /= 10);
    print(&digits[i]);
}

static uint32_t count_primes(void)
{
    uint32_t count = 0;

    for(uint32_t i = 2; i < LIMIT; i++) {
        if(composite[i]) continue;
        count++;
        for(uint32_t j = i * i; j < LIMIT; j += i) composite[j] = 1;
    }
    return count;
}

void trap_handler(uint32_t cause, uint32_t pc)
{
    print("TRAP cause=");
    print_number(cause);
    print(" pc=");
    print_number(pc);
    print("\n");
}

int main(void)
{
    uint32_t cycles, instructions, start_cycle, start_instret, primes;

    print("Hello from RV32IM on ZCU104\n");

    __asm__ volatile("csrr %0, mcycle" : "=r"(start_cycle));
    __asm__ volatile("csrr %0, minstret" : "=r"(start_instret));
    primes = count_primes();
    __asm__ volatile("csrr %0, mcycle" : "=r"(cycles));
    __asm__ volatile("csrr %0, minstret" : "=r"(instructions));
    cycles -= start_cycle;
    instructions -= start_instret;

    print("Primes below 1000: ");
    print_number(primes);
    print("\nCycles: ");
    print_number(cycles);
    print(", instructions: ");
    print_number(instructions);
    print(primes == 168 ? "\nPASS\n" : "\nFAIL\n");
    return 0;
}
