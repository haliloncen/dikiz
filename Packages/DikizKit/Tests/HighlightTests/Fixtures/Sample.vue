<template>
  <button @click="add">{{ label }}: {{ count }}</button>
</template>

<script setup lang="ts">
import { ref } from 'vue'
const count = ref<number>(0)
const label = 'Clicks'
function add() { count.value++ }
</script>

<style scoped lang="scss">
button { color: $primary; }
</style>
