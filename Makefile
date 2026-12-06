
CC       := gcc
CXX      := g++
Z80ASM   := z80asm
PYTHON   := python
TARGET   := spc1000

# Directories & Generated Files
SRC_DIR  := src
OBJ_DIR  := build/obj
BIN_DIR  := build
DOS_ASM  := $(SRC_DIR)/dos.asm
DOS_ROM  := spcdos.rom
ROM_C    := $(SRC_DIR)/rom.c
ROM_GEN  := tool/gen_romc.py

# SDL2 flags via sdl2-config
SDL_CFLAGS  := $(shell sdl2-config --cflags)
SDL_LDFLAGS := $(shell sdl2-config --libs)

# Compiler and Linker flags
CFLAGS   := -O2 -Wall -I$(SRC_DIR) $(SDL_CFLAGS)
CXXFLAGS := -O2 -Wall -std=c++11 -I$(SRC_DIR) $(SDL_CFLAGS)
LDFLAGS  := $(SDL_LDFLAGS) -lm

# Automatically find all C and C++ source files, ensuring $(ROM_C) is included
C_SRCS   := $(sort $(shell find $(SRC_DIR) -name '*.c') $(ROM_C))
CXX_SRCS := $(shell find $(SRC_DIR) -name '*.cpp')

# Conditionally include spc1000_jni.* only if ANDROID is defined
ifdef ANDROID
    CFLAGS   += -DANDROID
    CXXFLAGS += -DANDROID
else
    C_SRCS   := $(filter-out %/spc1000_jni.c, $(C_SRCS))
    CXX_SRCS := $(filter-out %/spc1000_jni.cpp, $(CXX_SRCS))
endif

# Map source files to object files in build/obj/
OBJS     := $(patsubst $(SRC_DIR)/%.c, $(OBJ_DIR)/%.o, $(C_SRCS)) \
            $(patsubst $(SRC_DIR)/%.cpp, $(OBJ_DIR)/%.o, $(CXX_SRCS))

# Determine whether to link with C or C++ compiler
LINKER   := $(if $(CXX_SRCS),$(CXX),$(CC))

.PHONY: all clean run

all: $(BIN_DIR)/$(TARGET)

# Assemble dos.asm into spcdos.rom
$(DOS_ROM): $(DOS_ASM)
	$(Z80ASM) -i $< -o $@

# Generate src/rom.c from spcdos.rom
$(ROM_C): $(DOS_ROM) $(ROM_GEN)
	$(PYTHON) $(ROM_GEN) ./$< > $@

# Link the final executable
$(BIN_DIR)/$(TARGET): $(OBJS)
	@mkdir -p $(dir $@)
	$(LINKER) $(OBJS) -o $@ $(LDFLAGS)

# Compile C source files (depends on $(ROM_C) being generated first)
$(OBJ_DIR)/%.o: $(SRC_DIR)/%.c $(ROM_C)
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -c $< -o $@

# Compile C++ source files (depends on $(ROM_C) being generated first)
$(OBJ_DIR)/%.o: $(SRC_DIR)/%.cpp $(ROM_C)
	@mkdir -p $(dir $@)
	$(CXX) $(CXXFLAGS) -c $< -o $@

# Run the compiled emulator
run: all
	./$(BIN_DIR)/$(TARGET)

# Remove build artifacts and generated ROM files
clean:
	rm -rf $(BIN_DIR) $(DOS_ROM) $(ROM_C)

